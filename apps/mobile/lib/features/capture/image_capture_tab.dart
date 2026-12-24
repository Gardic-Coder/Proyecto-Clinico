import 'dart:io';

import 'package:flutter/material.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:image_picker/image_picker.dart';

import '../../api/models.dart';
import '../../app/router/app_routes.dart';
import '../../app/state/app_scope.dart';
import '../../platform/storage/temp_file_cleaner.dart';
import '../../storage/uuid_v7.dart';
import 'capture_controller.dart';
import 'capture_mode.dart';
import 'capture_to_template_flow.dart';
import 'image_review_screen.dart';
import 'page_train/page_train_models.dart';
import 'widgets/page_train_summary_card.dart';
import 'widgets/result_card.dart';
import 'widgets/status_banner.dart';

typedef ImageReviewCallback = Future<ImageReviewResult?> Function(
  BuildContext context,
  File file,
  String filename,
);

class ImageCaptureTab extends StatefulWidget {
  const ImageCaptureTab({
    super.key,
    this.onReviewImage,
  });

  final ImageReviewCallback? onReviewImage;

  @override
  State<ImageCaptureTab> createState() => _ImageCaptureTabState();
}

class _ImageCaptureTabState extends State<ImageCaptureTab> {
  final _picker = ImagePicker();
  final _controller = CaptureController();
  PageTrainResult? _trainResult;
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

  @override
  void dispose() {
    _tempCleaner?.unregisterEphemeralBufferCleaner(_controller.clearResult);
    _controller.dispose();
    super.dispose();
  }

  Future<void> _deleteTempPaths(Iterable<String> paths) async {
    final cleaner = _tempCleaner;
    if (cleaner != null) {
      await cleaner.cleanFlowArtifacts(paths);
      return;
    }
    for (final path in paths) {
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  Future<void> _openImageReview(
    File file,
    String filename, {
    bool deleteSourceAfterFlow = false,
  }) async {
    final api = SessionScope.of(context).api;
    final defaultOriginals = AiSettingsScope.of(context).showOriginalsByDefault;

    final ImageReviewResult? review;
    try {
      if (widget.onReviewImage != null) {
        review = await widget.onReviewImage!(context, file, filename);
      } else {
        review = await Navigator.of(context).push<ImageReviewResult>(
          MaterialPageRoute(
            builder: (_) => ImageReviewScreen(
              sourceFile: file,
              filename: filename,
            ),
          ),
        );
      }
      if (review == null || !mounted) return;

      try {
        await _controller.submitRemote(
          api: api,
          kind: CaptureMode.image.apiKind,
          file: review.file,
          filename: review.filename,
          defaultOriginals: defaultOriginals,
          options: {
            'engine': review.engine,
            'preprocess': review.preprocessMode,
          },
        );
      } finally {
        if (review.file.path != file.path) {
          await _deleteTempPaths([review.file.path]);
        }
      }
    } finally {
      if (deleteSourceAfterFlow) {
        await _deleteTempPaths([file.path]);
      }
    }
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
      await _openImageReview(
        File(images.first),
        'escaneo.jpg',
        deleteSourceAfterFlow: true,
      );
    } catch (e) {
      final msg = '$e';
      if (msg.toLowerCase().contains('cancelled') ||
          msg.toLowerCase().contains('canceled')) {
        return;
      }
      if (mounted) {
        _controller.setError(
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
      if (mounted) {
        _controller.setError('No se pudo obtener la imagen: $e');
      }
    }
  }

  Future<void> _openPageTrain() async {
    final result = await Navigator.of(context).pushNamed<PageTrainResult>(
      AppRoutes.pageTrain,
    );
    if (result == null || !mounted) return;
    setState(() => _trainResult = result);
  }

  Future<void> _sendTrainToTemplate(PageTrainResult result) async {
    final storage = StorageScope.maybeOf(context);
    final registry = storage?.templateRegistry;
    final available = registry?.all() ?? const [];
    if (available.isEmpty) {
      _controller.setError('No hay plantillas locales disponibles.');
      return;
    }
    final template = available.first;
    final version = template.activeVersion;
    if (version == null) return;

    final activePatient = ActivePatientScope.maybeOf(context);
    const coordinator = CaptureToTemplateCoordinator();
    final ingestion = await coordinator.runFromPageTrainResult(
      result: result,
      template: version,
      noteId: UuidV7.generate(),
      patient: activePatient?.patient,
    );
    if (!mounted) return;
    if (!ingestion.isDone || ingestion.fragments.isEmpty) {
      _controller.setError(
        ingestion.errorMessage ?? 'No se pudo mapear el texto extraído.',
      );
      return;
    }
    final dateLabel = DateTime.now().toIso8601String().split('T').first;
    await Navigator.of(context).pushNamed<bool>(
      AppRoutes.notebook,
      arguments: NotebookRouteArgs(
        templateId: template.id,
        patientId: activePatient?.patientId,
        initialTitle: '${version.title} (OCR) — $dateLabel',
        initialFragments: ingestion.fragments,
        initialFieldMap: ingestion.fieldMap,
        initialPiiMapping: ingestion.egress?.mapping,
        initialUsedServer: ingestion.telemetry.usedServer,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final job = _controller.job;
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(CaptureMode.image.label, style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              'Escanea una hoja ajustando bordes y filtros, o elige de cámara/galería. '
              'Para varias hojas, usa el tren multipágina.',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _controller.busy ? null : _scanDocument,
              icon: const Icon(Icons.document_scanner_outlined),
              label: const Text('Escanear documento (bordes + filtros)'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
            ),
            const SizedBox(height: 10),
            FilledButton.tonalIcon(
              onPressed: _controller.busy ? null : _openPageTrain,
              icon: const Icon(Icons.collections_outlined),
              label: const Text('Tren multipágina (hasta 10 fotos)'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(46),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: _controller.busy
                        ? null
                        : () => _pickImage(ImageSource.camera),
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
                    onPressed: _controller.busy
                        ? null
                        : () => _pickImage(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('Galería'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(46),
                    ),
                  ),
                ),
              ],
            ),
            if (_trainResult != null) ...[
              const SizedBox(height: 20),
              PageTrainSummaryCard(
                result: _trainResult!,
                onClear: () => setState(() => _trainResult = null),
                onUseForTemplate: () => _sendTrainToTemplate(_trainResult!),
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
                onValidateServerDeid: null,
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
