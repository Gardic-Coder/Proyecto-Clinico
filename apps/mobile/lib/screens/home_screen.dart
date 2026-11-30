import "dart:async";
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../ai/local_asr_service.dart';
import '../ai/local_deid.dart';
import '../api/api_client.dart';
import '../api/models.dart';
import '../main.dart';
import 'ai_settings_screen.dart';
import 'image_review_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _index = 0;

  void _openAiSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const AiSettingsScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('MedNexo'),
            if ((session.email ?? '').isNotEmpty)
              Text(
                session.email!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Configuración de IA',
            icon: const Icon(Icons.tune),
            onPressed: _openAiSettings,
          ),
          IconButton(
            tooltip: 'Cerrar sesión',
            icon: const Icon(Icons.logout),
            onPressed: session.logout,
          ),
        ],
      ),
      body: IndexedStack(
        index: _index,
        children: [
          _UploadTab(
            kind: 'ocr',
            title: 'Imagen',
            hint: 'Escanea una hoja ajustando bordes y filtros, o elige de cámara/galería.',
            onOpenSettings: _openAiSettings,
          ),
          _UploadTab(
            kind: 'asr',
            title: 'Audio',
            hint: 'Graba la consulta o sube un archivo de audio (local o servidor).',
            onOpenSettings: _openAiSettings,
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.image_outlined),
            selectedIcon: Icon(Icons.image),
            label: 'Imagen',
          ),
          NavigationDestination(
            icon: Icon(Icons.mic_none),
            selectedIcon: Icon(Icons.mic),
            label: 'Audio',
          ),
        ],
      ),
    );
  }
}

class _UploadTab extends StatefulWidget {
  const _UploadTab({
    required this.kind,
    required this.title,
    required this.hint,
    required this.onOpenSettings,
  });

  final String kind;
  final String title;
  final String hint;
  final VoidCallback onOpenSettings;

  @override
  State<_UploadTab> createState() => _UploadTabState();
}

class _UploadTabState extends State<_UploadTab> {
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

  final _picker = ImagePicker();
  final _recorder = AudioRecorder();

  bool _busy = false;
  bool _checkingServerDeid = false;
  String? _stage;
  String? _error;
  Job? _job;
  bool _isLocalResult = false;
  bool _showOriginals = true;
  bool _initializedShowOriginals = false;

  bool _recording = false;
  String? _audioPath;
  String? _audioFilename;
  Duration _elapsed = Duration.zero;
  Timer? _ticker;

  bool get _isAudio => widget.kind == 'asr';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initializedShowOriginals) {
      _showOriginals = AiSettingsScope.of(context).showOriginalsByDefault;
      _initializedShowOriginals = true;
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    unawaited(_recorder.dispose());
    super.dispose();
  }

  Future<void> _openImageReview(File file, String filename) async {
    final review = await Navigator.of(context).push<ImageReviewResult>(
      MaterialPageRoute(
        builder: (_) => ImageReviewScreen(
          sourceFile: file,
          filename: filename,
        ),
      ),
    );
    if (review == null || !mounted) return;
    await _submitRemote(
      review.file,
      review.filename,
      options: {
        'engine': review.engine,
        'preprocess': review.preprocessMode,
      },
    );
  }

  Future<void> _scanDocument() async {
    final scanner = DocumentScanner(
      options: DocumentScannerOptions(
        documentFormats: {DocumentFormat.jpeg},
        mode: ScannerMode.full,
        isGalleryImport: true,
        pageLimit: 1,
      ),
    );
    try {
      final result = await scanner.scanDocument();
      final images = result.images;
      if (images == null || images.isEmpty || !mounted) return;
      final path = images.first;
      await _openImageReview(File(path), 'escaneo.jpg');
    } catch (e) {
      final msg = '$e';
      // Cancelación normal por el usuario al presionar atrás en el escáner.
      if (msg.toLowerCase().contains('cancelled') ||
          msg.toLowerCase().contains('canceled')) {
        return;
      }
      if (mounted) {
        setState(
          () => _error =
              'No se pudo abrir el escáner de documentos. Puedes usar Cámara o Galería mientras tanto.\n(${msg.split('\n').first})',
        );
      }
    } finally {
      await scanner.close();
    }
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(
        source: source,
        maxWidth: 2400,
        imageQuality: 90,
      );
      if (picked == null || !mounted) return;
      await _openImageReview(File(picked.path), picked.name);
    } catch (e) {
      if (mounted) setState(() => _error = 'No se pudo obtener la imagen: $e');
    }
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
        setState(() => _error = 'No se pudo acceder al archivo seleccionado');
        return;
      }
      setState(() {
        _audioPath = picked.path;
        _audioFilename = picked.name;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'No se pudo seleccionar el audio: $e');
    }
  }

  Future<void> _toggleRecording() async {
    if (_recording) {
      final path = await _recorder.stop();
      _ticker?.cancel();
      setState(() {
        _recording = false;
        _audioPath = path;
        _audioFilename = 'consulta.wav';
      });
      return;
    }

    if (!await _recorder.hasPermission()) {
      setState(() => _error = 'Permiso de micrófono denegado');
      return;
    }

    final dir = await getTemporaryDirectory();
    final path =
        '${dir.path}/mednexo-${DateTime.now().millisecondsSinceEpoch}.wav';
    await _recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.wav,
        sampleRate: 16000,
        numChannels: 1,
      ),
      path: path,
    );
    setState(() {
      _recording = true;
      _audioPath = null;
      _audioFilename = null;
      _error = null;
      _elapsed = Duration.zero;
    });
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _elapsed += const Duration(seconds: 1));
      }
    });
  }

  Future<void> _submitRemote(
    File file,
    String filename, {
    Map<String, dynamic>? options,
  }) async {
    final defaultOriginals = AiSettingsScope.of(context).showOriginalsByDefault;
    setState(() {
      _busy = true;
      _error = null;
      _job = null;
      _isLocalResult = false;
      _showOriginals = defaultOriginals;
      _stage = 'Subiendo…';
    });

    final api = SessionScope.of(context).api;
    try {
      final created = await api.createJob(
        kind: widget.kind,
        file: file,
        filename: filename,
        options: options,
      );
      setState(() {
        _job = created;
        _stage = 'Procesando en servidor…';
      });

      final done = await api.waitForJob(created.id, onUpdate: (job) {
        if (mounted) setState(() => _job = job);
      });
      if (!mounted) return;
      setState(() {
        _job = done;
        _error = done.status == JobStatus.failed
            ? (done.error ?? 'El procesamiento falló')
            : null;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Error inesperado: $e');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _stage = null;
        });
      }
    }
  }

  Future<void> _submitAudioLocal(String path) async {
    final ai = AiSettingsScope.of(context);
    setState(() {
      _busy = true;
      _error = null;
      _job = null;
      _isLocalResult = true;
      _showOriginals = ai.showOriginalsByDefault;
      _stage = 'Transcribiendo localmente (${ai.localModel.label})…';
    });

    try {
      final tr = await LocalAsrService.transcribeFile(
        path,
        model: ai.localModel,
        language: 'es',
      );
      final deid = LocalDeid.scan(tr.text);
      final segments = tr.segments
          .map(
            (s) => JobSegment(
              start: s.start,
              end: s.end,
              text: _applyMapping(deid.mapping, s.text),
            ),
          )
          .toList();

      if (!mounted) return;
      setState(() {
        _job = Job(
          id: 'local-${DateTime.now().millisecondsSinceEpoch}',
          kind: 'asr',
          status: JobStatus.done,
          createdAt: DateTime.now(),
          modelName: tr.modelName,
          modelVersion: 'on-device + deid-local',
          latencyMs: tr.latencyMs,
          mapping: deid.mapping,
          result: JobResult(
            text: deid.text,
            entities: deid.entities,
            segments: segments,
            durationSeconds: tr.durationSeconds,
            language: 'es',
          ),
        );
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _stage = null;
        });
      }
    }
  }

  /// Permite validar el texto transcrito localmente contra el DeID completo del servidor
  /// (spaCy + números dictados) sin guardar el texto ni el audio en el servidor.
  Future<void> _validateWithServerDeid() async {
    final current = _job;
    if (current == null || current.result == null) return;
    final originalText = _restoreText(current.result!.text, current.mapping);
    if (originalText.trim().isEmpty) return;

    setState(() {
      _checkingServerDeid = true;
      _error = null;
    });

    final api = SessionScope.of(context).api;
    try {
      final deid = await api.deidScan(originalText, mode: 'display');
      final origSegments = current.result!.segments
          .map(
            (s) => JobSegment(
              start: s.start,
              end: s.end,
              text: _applyMapping(
                deid.mapping,
                _restoreText(s.text, current.mapping),
              ),
            ),
          )
          .toList();

      if (!mounted) return;
      setState(() {
        _job = Job(
          id: current.id,
          kind: current.kind,
          status: current.status,
          createdAt: current.createdAt,
          modelName: current.modelName,
          modelVersion: 'on-device + deid-servidor',
          latencyMs: current.latencyMs,
          mapping: deid.mapping,
          result: JobResult(
            text: deid.text,
            entities: deid.entities,
            segments: origSegments,
            durationSeconds: current.result!.durationSeconds,
            language: current.result!.language,
          ),
        );
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Error al validar DeID: $e');
    } finally {
      if (mounted) setState(() => _checkingServerDeid = false);
    }
  }

  Future<void> _submitAudio() async {
    final path = _audioPath;
    if (path == null) return;
    final filename = _audioFilename ?? 'consulta.wav';
    final useLocal = AiSettingsScope.of(context).useLocalAsr;
    if (useLocal) {
      await _submitAudioLocal(path);
    } else {
      await _submitRemote(File(path), filename);
    }
    if (mounted) {
      setState(() {
        _audioPath = null;
        _audioFilename = null;
      });
    }
  }

  static String _applyMapping(Map<String, String> mapping, String text) {
    var out = text;
    for (final e in mapping.entries) {
      if (e.value.isNotEmpty) {
        out = out.replaceAll(e.value, e.key);
      }
    }
    return out;
  }

  static String _restoreText(String text, Map<String, String> mapping) {
    var out = text;
    for (final e in mapping.entries) {
      out = out.replaceAll(e.key, e.value);
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ai = AiSettingsScope.of(context);

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            Expanded(child: Text(widget.title, style: theme.textTheme.titleLarge)),
            if (_isAudio)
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
          widget.hint,
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 20),
        if (_isAudio) _buildAudioControls(theme) else _buildImageControls(),
        if (_stage != null) ...[
          const SizedBox(height: 20),
          Row(
            children: [
              const SizedBox(
                height: 18,
                width: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(_stage!)),
            ],
          ),
        ],
        if (_error != null) ...[
          const SizedBox(height: 18),
          _Banner(
            icon: Icons.error_outline,
            text: _error!,
            color: theme.colorScheme.errorContainer,
            onColor: theme.colorScheme.onErrorContainer,
          ),
        ],
        if (_job != null && _job!.result != null) ...[
          const SizedBox(height: 20),
          _ResultCard(
            job: _job!,
            showOriginals: _showOriginals,
            isLocalResult: _isLocalResult,
            checkingServerDeid: _checkingServerDeid,
            onValidateServerDeid:
                _isLocalResult ? _validateWithServerDeid : null,
            onToggleOriginals: _job!.hasMapping
                ? (value) => setState(() => _showOriginals = value)
                : null,
          ),
        ],
        if (_job != null && _job!.status == JobStatus.done && _job!.result == null)
          const Padding(
            padding: EdgeInsets.only(top: 20),
            child: Text('El trabajo terminó sin resultado.'),
          ),
      ],
    );
  }

  Widget _buildImageControls() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          onPressed: _busy ? null : _scanDocument,
          icon: const Icon(Icons.document_scanner_outlined),
          label: const Text('Escanear documento (bordes + filtros)'),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: _busy ? null : () => _pickImage(ImageSource.camera),
                icon: const Icon(Icons.photo_camera_outlined),
                label: const Text('Cámara'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(46),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: _busy ? null : () => _pickImage(ImageSource.gallery),
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('Galería'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(46),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildAudioControls(ThemeData theme) {
    final mm = _elapsed.inMinutes.toString().padLeft(2, '0');
    final ss = (_elapsed.inSeconds % 60).toString().padLeft(2, '0');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          onPressed: _busy ? null : _toggleRecording,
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
          onPressed: (_busy || _recording) ? null : _pickAudioFile,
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
                onPressed: _busy
                    ? null
                    : () => setState(() {
                          _audioPath = null;
                          _audioFilename = null;
                        }),
                child: const Text('Descartar'),
              ),
            ],
          ),
          FilledButton.tonalIcon(
            onPressed: _busy ? null : _submitAudio,
            icon: const Icon(Icons.transcribe_outlined),
            label: Text(
              AiSettingsScope.of(context).useLocalAsr
                  ? 'Transcribir localmente'
                  : 'Transcribir en servidor',
            ),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(44),
            ),
          ),
        ],
      ],
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({
    required this.job,
    required this.showOriginals,
    required this.isLocalResult,
    required this.checkingServerDeid,
    required this.onValidateServerDeid,
    required this.onToggleOriginals,
  });

  final Job job;
  final bool showOriginals;
  final bool isLocalResult;
  final bool checkingServerDeid;
  final VoidCallback? onValidateServerDeid;
  final ValueChanged<bool>? onToggleOriginals;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final result = job.result!;
    final text = showOriginals ? _restore(result.text, job.mapping) : result.text;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.check_circle_outline,
                  size: 20,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    showOriginals
                        ? 'Texto íntegro (local)'
                        : 'Vista anonimizada (prueba DeID)',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                if (job.latencyMs != null)
                  Text(
                    '${(job.latencyMs! / 1000).toStringAsFixed(1)} s',
                    style: theme.textTheme.bodySmall,
                  ),
              ],
            ),
            if (result.entities.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final entity in result.entities)
                    Chip(
                      label: Text('${entity.label} ×${entity.count}'),
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: SelectableText(text.isEmpty ? '(sin texto)' : text),
            ),
            if (onToggleOriginals != null) ...[
              const SizedBox(height: 6),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: !showOriginals,
                onChanged: (anonymize) => onToggleOriginals!(!anonymize),
                title: const Text('Vista anonimizada (validar DeID)'),
                subtitle: Text(
                  isLocalResult
                      ? 'Muestra qué campos se ocultarían antes de enviar al servidor.'
                      : 'El mapeo reversible del servidor expira en una hora.',
                ),
              ),
            ],
            if (onValidateServerDeid != null) ...[
              const SizedBox(height: 4),
              OutlinedButton.icon(
                onPressed: checkingServerDeid ? null : onValidateServerDeid,
                icon: checkingServerDeid
                    ? const SizedBox(
                        height: 16,
                        width: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.verified_user_outlined, size: 18),
                label: const Text('Validar también con DeID del servidor (spaCy)'),
              ),
            ],
            if (result.segments.isNotEmpty) ...[
              const Divider(height: 24),
              Text('Segmentos', style: theme.textTheme.labelLarge),
              const SizedBox(height: 6),
              for (final segment in result.segments.take(30))
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '${_mmss(segment.start)}  ${showOriginals ? _restore(segment.text, job.mapping) : segment.text}',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
            ],
            if (job.modelName != null) ...[
              const SizedBox(height: 10),
              Text(
                [
                  job.modelName,
                  if (job.modelVersion != null) job.modelVersion,
                  if (result.language != null) 'idioma ${result.language}',
                ].whereType<String>().join(' · '),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _restore(String text, Map<String, String> mapping) {
    var out = text;
    for (final entry in mapping.entries) {
      out = out.replaceAll(entry.key, entry.value);
    }
    return out;
  }

  static String _mmss(double seconds) {
    final total = seconds.round();
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.icon,
    required this.text,
    required this.color,
    required this.onColor,
  });

  final IconData icon;
  final String text;
  final Color color;
  final Color onColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: onColor, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: TextStyle(color: onColor))),
        ],
      ),
    );
  }
}
