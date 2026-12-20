import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../ai/field_mapping.dart';
import '../../ai/ingestion/ingestion_models.dart';
import '../../ai/rag/offline_rag_engine.dart';
import '../../app/router/app_routes.dart';
import '../../app/state/app_scope.dart';
import '../../design_system/design_system.dart';
import '../../patients/models/patient.dart';
import '../../platform/storage/clinical_storage.dart';
import '../../storage/uuid_v7.dart';
import '../../templates/models/note_fragment.dart';
import '../../templates/models/note_models.dart';
import '../../templates/models/template_models.dart';
import '../../templates/registry/template_registry.dart';
import '../capture/capture_to_template_flow.dart';
import '../capture/page_train/page_train_models.dart';
import '../import/document_import_models.dart';
import '../import/document_import_sheet.dart';
import '../import/document_importer_factory.dart';
import 'notebook_controller.dart';
import 'notebook_preview_screen.dart';
import 'notebook_style.dart';

/// Libreta inteligente con fragmentos coloreados, etiquetas y reasignación.
///
/// Acepta texto libre (pegado, escrito o dictado por el teclado del sistema),
/// lo divide en fragmentos y ejecuta el mapeo heurístico on-device. El usuario
/// puede reasignar cada fragmento tocándolo. El temporizador de autosave
/// persiste en la copia cifrada única y se restaura al volver a abrir.
class NotebookScreen extends StatefulWidget {
  const NotebookScreen({
    super.key,
    this.noteId,
    this.templateId,
    this.patientId,
    this.initialTitle,
    this.initialFragments,
    this.initialFieldMap,
    this.initialPiiMapping,
    this.initialUsedServer = false,
    this.captureCoordinator = const CaptureToTemplateCoordinator(),
    this.onCapturePhotos,
    this.onImportDocument,
    this.autosaveDebounce = const Duration(milliseconds: 1200),
  });

  final String? noteId;
  final String? templateId;
  final String? patientId;
  final String? initialTitle;
  final List<NoteFragment>? initialFragments;
  final FieldMapResult? initialFieldMap;
  final Map<String, String>? initialPiiMapping;
  final bool initialUsedServer;
  final CaptureToTemplateCoordinator captureCoordinator;
  final Future<PageTrainResult?> Function(BuildContext context)?
      onCapturePhotos;
  final Future<ImportedDocument?> Function(BuildContext context)?
      onImportDocument;
  final Duration autosaveDebounce;

  @override
  State<NotebookScreen> createState() => _NotebookScreenState();
}

class _NotebookScreenState extends State<NotebookScreen> {
  final _titleController = TextEditingController();
  final _pasteController = TextEditingController();
  Timer? _autosaveTimer;

  NotebookController? _controller;
  NoteRepository? _noteRepository;
  NoteDraftStore? _draftStore;
  Map<String, FieldStyle> _styles = const {};
  String _patientId = kPlaceholderPatientId;
  String? _encounterId;
  NoteStatus _status = NoteStatus.draft;
  String? _error;
  bool _loading = true;
  bool _saving = false;
  bool _ingesting = false;
  bool _ingestCancelled = false;
  String? _ingestStageLabel;
  Future<void> Function()? _retryLastIngestion;
  bool _restoredDraft = false;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    _titleController.addListener(_onTitleChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _autosaveTimer?.cancel();
    _titleController.removeListener(_onTitleChanged);
    _titleController.dispose();
    _pasteController.dispose();
    final controller = _controller;
    if (controller != null && _dirty) {
      unawaited(_saveDraft());
    }
    controller?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final storage = StorageScope.maybeOf(context);
    final ragEngine = RagEngineScope.maybeOf(context);
    final registry = storage?.templateRegistry;
    final noteRepository = storage?.noteRepository;
    if (storage == null ||
        !storage.isReady ||
        registry == null ||
        noteRepository == null) {
      if (!mounted) return;
      setState(() {
        _error = 'El almacenamiento local cifrado no está disponible.';
        _loading = false;
      });
      return;
    }

    try {
      Note? note;
      TemplateVersion? version;
      var fragments = <NoteFragment>[];

      if (widget.noteId != null) {
        final bundle = await noteRepository.getNoteWithFragments(widget.noteId!);
        if (bundle == null) {
          throw StateError('La nota ya no existe.');
        }
        note = bundle.note;
        fragments = bundle.fragments;
        version = await storage.getTemplateVersion(
              note.templateId,
              note.templateVersion,
            ) ??
            registry.byId(note.templateId)?.activeVersion;
      } else {
        version = _resolveNewTemplate(registry);
        if (version != null) {
          final now = DateTime.now().toUtc();
          note = Note(
            id: UuidV7.generate(),
            patientId: widget.patientId ?? kPlaceholderPatientId,
            templateId: version.templateId,
            templateVersion: version.version,
            contractVersion: kNoteContractVersion,
            title: 'Libreta — ${DateTime.now().toIso8601String().split('T').first}',
            status: NoteStatus.draft,
            values: const [],
            createdAt: now,
            updatedAt: now,
          );
        }
      }

      if (version == null || note == null) {
        throw StateError('No se encontró una plantilla válida.');
      }
      final resolvedVersion = version;
      final resolvedNote = note;

      final draftStore = storage.noteDraftStore;
      final hasInitialFragments =
          widget.initialFragments != null && widget.initialFragments!.isNotEmpty;
      final draft = hasInitialFragments ? null : await draftStore?.loadDraft();
      if (draft != null && await _canRestoreDraft(draft, resolvedNote, noteRepository)) {
        note = resolvedNote.copyWith(
          title: draft.title,
          patientId: draft.patientId,
          status: draft.status,
          values: draft.values,
        );
        fragments = draft.fragments ?? fragments;
        // Un draft nuevo no tiene nota persistida: al reabrir se genera otro id.
        fragments = [
          for (final fragment in fragments)
            fragment.noteId == note.id
                ? fragment
                : fragment.copyWith(noteId: note.id),
        ];
        _restoredDraft = true;
      } else {
        note = widget.initialTitle != null &&
                widget.initialTitle!.trim().isNotEmpty
            ? resolvedNote.copyWith(title: widget.initialTitle!.trim())
            : resolvedNote;
      }

      _noteRepository = noteRepository;
      _draftStore = draftStore;
      _patientId = note.patientId;
      _encounterId = note.encounterId;
      _status = note.status;
      _titleController.text = note.title;

      final controller = NotebookController(
        note: note,
        template: resolvedVersion,
        fragments: fragments,
        backend: ragEngine?.activeFieldMapBackend(),
      );
      if (hasInitialFragments) {
        await controller.ingestFragments(
          widget.initialFragments!,
          precomputedMap: widget.initialFieldMap,
          piiMapping: widget.initialPiiMapping,
          usedServer: widget.initialUsedServer,
        );
      }
      controller.addListener(_onControllerChanged);

      if (!mounted) return;
      setState(() {
        _controller = controller;
        _styles = buildFieldStyles(
          resolvedVersion,
          Theme.of(context).colorScheme,
        );
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo abrir la libreta: $e';
        _loading = false;
      });
    }
  }

  TemplateVersion? _resolveNewTemplate(TemplateRegistry registry) {
    final wanted = widget.templateId;
    if (wanted != null && wanted.isNotEmpty) {
      final template = registry.byId(wanted);
      if (template != null) return template.activeVersion;
    }
    final all = registry.all();
    return all.isEmpty ? null : all.first.activeVersion;
  }

  Future<bool> _canRestoreDraft(
    NoteAutosaveDraft draft,
    Note note,
    NoteRepository repository,
  ) async {
    if (draft.fragments == null || draft.fragments!.isEmpty) return false;
    if (draft.templateId != note.templateId ||
        draft.templateVersion != note.templateVersion) {
      return false;
    }
    if (widget.noteId != null) {
      return draft.sourceNoteId == widget.noteId;
    }
    final sourceId = draft.sourceNoteId;
    if (sourceId == null) return true;
    return await repository.getNoteById(sourceId) == null;
  }

  void _onTitleChanged() {
    _dirty = true;
    _scheduleDraft();
  }

  void _onControllerChanged() {
    _dirty = true;
    _scheduleDraft();
    if (mounted) setState(() {});
  }

  void _scheduleDraft() {
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(widget.autosaveDebounce, _saveDraft);
  }

  Future<void> _saveDraft() async {
    final controller = _controller;
    final store = _draftStore;
    if (controller == null || store == null) return;
    try {
      await store.saveDraft(
        controller.buildDraft(
          title: _titleController.text,
          patientId: _patientId,
          encounterId: _encounterId,
          status: _status,
          includeSourceNoteId: widget.noteId != null,
        ),
      );
    } catch (_) {
      // Mejor esfuerzo: no se interrumpe la edición por un fallo de autosave.
    }
  }

  Future<void> _analyzePastedText() async {
    final text = _pasteController.text.trim();
    if (text.isEmpty) {
      _showMessage('Pega o escribe primero el texto libre.');
      return;
    }
    await _controller?.importText(text);
    _pasteController.clear();
  }

  CaptureToTemplateCoordinator _activeCoordinator() {
    final ragEngine = RagEngineScope.maybeOf(context);
    if (ragEngine != null &&
        ragEngine.isProActive &&
        widget.captureCoordinator.fieldMapBackend is HeuristicFieldMapBackend) {
      return CaptureToTemplateCoordinator(
        fieldMapBackend: ragEngine.activeFieldMapBackend(),
      );
    }
    return widget.captureCoordinator;
  }

  Future<void> _captureFromPhotos() async {
    final controller = _controller;
    if (controller == null || _ingesting || controller.busy) return;

    final result = widget.onCapturePhotos != null
        ? await widget.onCapturePhotos!(context)
        : await Navigator.of(context).pushNamed<PageTrainResult>(
            AppRoutes.pageTrain,
          );
    if (result == null || !mounted) return;

    final coordinator = _activeCoordinator();
    final jobId = UuidV7.generate();
    await _runUnifiedIngestion(
      jobId: jobId,
      run: () => coordinator.runFromPageTrainResult(
        result: result,
        template: controller.template,
        noteId: controller.note.id,
        jobId: jobId,
        patient: ActivePatientScope.maybeOf(context)?.patient,
        isCancelled: () => _ingestCancelled,
        onProgress: _onIngestionProgress,
      ),
    );
  }

  Future<void> _importDocumentToNotebook() async {
    final controller = _controller;
    if (controller == null || _ingesting || controller.busy) return;

    ImportedDocument? document;
    if (widget.onImportDocument != null) {
      document = await widget.onImportDocument!(context);
    } else {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf', 'docx', 'doc'],
      );
      if (picked.isEmpty || !mounted) return;
      final file = picked.first;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      final importer = createDocumentImporter();
      try {
        document = await showDocumentImportSheet(
          context,
          fileName: file.name,
          bytes: bytes,
          importer: importer,
        );
      } finally {
        await importer.dispose();
      }
    }
    if (document == null || !mounted) return;

    final resolvedDoc = document;
    final coordinator = _activeCoordinator();
    final jobId = UuidV7.generate();
    await _runUnifiedIngestion(
      jobId: jobId,
      run: () => coordinator.runFromDocumentImport(
        document: resolvedDoc,
        template: controller.template,
        noteId: controller.note.id,
        jobId: jobId,
        patient: ActivePatientScope.maybeOf(context)?.patient,
        isCancelled: () => _ingestCancelled,
        onProgress: _onIngestionProgress,
      ),
    );
  }

  void _onIngestionProgress(IngestionProgress progress) {
    if (!mounted) return;
    final label = switch (progress.stage) {
      IngestionStage.extracting => 'Extrayendo texto…',
      IngestionStage.normalizing => 'Creando fragmentos…',
      IngestionStage.filtering => 'Verificando privacidad (PII)…',
      IngestionStage.mapping => 'Mapeando a campos de la plantilla…',
      IngestionStage.done => 'Completado',
    };
    setState(() => _ingestStageLabel = label);
  }

  Future<void> _runUnifiedIngestion({
    required String jobId,
    required Future<IngestionResult> Function() run,
  }) async {
    final controller = _controller;
    if (controller == null) return;
    setState(() {
      _ingesting = true;
      _ingestCancelled = false;
      _ingestStageLabel = 'Procesando captura…';
      _retryLastIngestion = null;
    });
    try {
      final result = await run();
      if (!mounted) return;
      if (result.status == IngestionStatus.cancelled) {
        setState(() {
          _ingesting = false;
          _ingestStageLabel = null;
        });
        _showMessage('Ingesta cancelada. La nota no fue modificada.');
        return;
      }
      if (!result.isDone) {
        setState(() {
          _ingesting = false;
          _ingestStageLabel = null;
          _retryLastIngestion = () => _runUnifiedIngestion(
                jobId: jobId,
                run: run,
              );
        });
        _showMessage(
          result.errorMessage ?? 'No se pudo completar la ingesta.',
        );
        return;
      }
      final added = await controller.ingestFragments(
        result.fragments,
        precomputedMap: result.fieldMap,
        piiMapping: result.egress?.mapping,
        usedServer: result.telemetry.usedServer,
      );
      if (!mounted) return;
      setState(() {
        _ingesting = false;
        _ingestStageLabel = null;
        _retryLastIngestion = null;
      });
      _showMessage(
        added > 0
            ? 'Se añadieron $added fragmento(s) y se sugirieron campos.'
            : 'Los fragmentos de esta captura ya estaban añadidos.',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _ingesting = false;
        _ingestStageLabel = null;
        _retryLastIngestion = () => _runUnifiedIngestion(
              jobId: jobId,
              run: run,
            );
      });
      _showMessage('Error al procesar la ingesta: $e');
    }
  }

  Future<void> _save() async {
    final controller = _controller;
    final repository = _noteRepository;
    if (controller == null || repository == null || _saving) return;
    _autosaveTimer?.cancel();
    setState(() => _saving = true);
    try {
      await controller.save(
        repository: repository,
        draftStore: _draftStore,
        title: _titleController.text,
        patientId: _patientId,
        encounterId: _encounterId,
        status: _status,
      );
      _autosaveTimer?.cancel();
      _dirty = false;
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _showMessage('No se pudo guardar la libreta: $e');
    }
  }

  Future<void> _editFragmentText(NoteFragment fragment) async {
    final controller = _controller;
    if (controller == null) return;
    final updated = await showDialog<String>(
      context: context,
      builder: (_) => _EditFragmentDialog(initialText: fragment.text),
    );
    if (updated == null || updated.isEmpty || !mounted) return;
    controller.editFragmentText(fragment.id, updated);
  }

  void _discardFragment(NoteFragment fragment) {
    final controller = _controller;
    if (controller == null) return;
    controller.discardFragment(fragment.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('Fragmento descartado.'),
          action: SnackBarAction(
            label: 'Deshacer',
            onPressed: controller.undo,
          ),
        ),
      );
  }

  Future<void> _reassign(NoteFragment fragment) async {
    final controller = _controller;
    if (controller == null) return;
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => _FieldPickerSheet(
        styles: _styles,
        currentField: fragment.fieldKey,
        suggestedField: controller.suggestedFieldFor(fragment.id),
      ),
    );
    if (selected == null || !mounted) return;
    final targetField =
        selected == _FieldPickerSheet.unassigned ? null : selected;
    controller.reassign(fragment.id, targetField);
    if (targetField != null) {
      final ragEngine = RagEngineScope.maybeOf(context);
      if (ragEngine != null) {
        unawaited(
          ragEngine.recordUserVocabularyCorrection(
            templateId: controller.template.templateId,
            fieldKey: targetField,
            fragmentText: fragment.text,
          ),
        );
      }
    }
  }

  String _combinedClinicalText(NotebookController controller) {
    final parts = <String>[
      for (final f in controller.fragments)
        if (!f.isDeleted && f.text.trim().isNotEmpty) f.text.trim(),
    ];
    final pasted = _pasteController.text.trim();
    if (parts.isEmpty && pasted.isNotEmpty) {
      parts.add(pasted);
    }
    return parts.join('\n');
  }

  Future<void> _openAiProScreen() async {
    await Navigator.of(context).pushNamed<void>(AppRoutes.aiProDlc);
    if (!mounted) return;
    final ragEngine = RagEngineScope.maybeOf(context);
    final controller = _controller;
    if (ragEngine != null && controller != null) {
      controller.updateBackend(ragEngine.activeFieldMapBackend());
      setState(() {});
    }
  }

  Future<void> _openCie10Sheet() async {
    final controller = _controller;
    final ragEngine = RagEngineScope.maybeOf(context);
    if (controller == null || ragEngine == null || !ragEngine.isProActive) return;

    final queryText = _combinedClinicalText(controller);
    if (queryText.isEmpty) {
      _showMessage('Añade texto o fotos en la libreta para sugerir códigos CIE-10.');
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetCtx) => _Cie10SuggestionsSheet(
        engine: ragEngine,
        initialText: queryText,
        onSelectCode: (suggestion) async {
          Navigator.of(sheetCtx).pop();
          final line = 'CIE-10 ${suggestion.code}: ${suggestion.description}';
          await controller.importText(line);
          // Si la plantilla tiene campo diagnóstico, asignarlo directamente.
          final diagKey = _findDiagnosisFieldKey(controller.template);
          if (diagKey != null && controller.fragments.isNotEmpty) {
            controller.reassign(controller.fragments.last.id, diagKey);
          }
          _showMessage('Añadido ${suggestion.code} a la libreta.');
        },
      ),
    );
  }

  String? _findDiagnosisFieldKey(TemplateVersion template) {
    for (final f in template.orderedFields) {
      final norm = '${f.key} ${f.label}'.toLowerCase();
      if (norm.contains('diagnost') || norm.contains('impresion')) {
        return f.key;
      }
    }
    return null;
  }

  Future<void> _openRelatedHistorySheet() async {
    final controller = _controller;
    final ragEngine = RagEngineScope.maybeOf(context);
    final repo = _noteRepository;
    if (controller == null || ragEngine == null || repo == null) return;

    final queryText = _combinedClinicalText(controller);
    if (queryText.isEmpty) {
      _showMessage('Añade contenido clínico para buscar historias relacionadas.');
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetCtx) => _RelatedHistorySheet(
        engine: ragEngine,
        noteRepository: repo,
        patientId: _patientId,
        currentNoteId: controller.note.id,
        queryText: queryText,
      ),
    );
  }

  Future<void> _openClinicalRagSheet() async {
    final controller = _controller;
    final ragEngine = RagEngineScope.maybeOf(context);
    if (controller == null || ragEngine == null) return;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetCtx) => _ClinicalRagSheet(
        engine: ragEngine,
        initialQuery: _combinedClinicalText(controller).split('\n').first,
      ),
    );
  }

  Future<void> _openPreview() async {
    final controller = _controller;
    final repository = _noteRepository;
    if (controller == null || repository == null || _saving) return;

    final reviewFields = <String>{
      ...controller.needsReview,
      for (final f in controller.fragments)
        if (f.fieldKey != null && controller.fragmentNeedsReview(f))
          f.fieldKey!,
    };
    final provenance = <String, String>{
      for (final f in controller.fragments)
        f.id: controller.provenanceLabelFor(f),
    };

    final result = await Navigator.of(context).push<NotebookPreviewResult>(
      MaterialPageRoute(
        builder: (_) => NotebookPreviewScreen(
          template: controller.template,
          initialTitle: _titleController.text,
          initialNote: controller.note,
          fragments: controller.fragments,
          reviewFieldKeys: reviewFields,
          provenanceByFragmentId: provenance,
          onCommit: ({
            required String title,
            required NoteStatus status,
            required Map<String, Object?> fieldOverrides,
          }) async {
            if (fieldOverrides.isNotEmpty) {
              controller.applyFieldOverrides(fieldOverrides);
            }
            _autosaveTimer?.cancel();
            await controller.save(
              repository: repository,
              draftStore: _draftStore,
              title: title,
              patientId: _patientId,
              encounterId: _encounterId,
              status: status,
            );
          },
        ),
      ),
    );

    if (!mounted || result == null) return;
    if (result.title.isNotEmpty && result.title != _titleController.text) {
      _titleController.text = result.title;
    }
    if (result.saved) {
      _autosaveTimer?.cancel();
      _dirty = false;
      Navigator.of(context).pop(true);
    } else if (result.fieldOverrides.isNotEmpty) {
      controller.applyFieldOverrides(result.fieldOverrides);
    }
  }

  Future<void> _showDocument() async {
    final controller = _controller;
    if (controller == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final note = controller.note;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.85,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Documento', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text(
                    _titleController.text,
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final style in _styles.values)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      style.icon,
                                      size: 16,
                                      color: style.color,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      style.label,
                                      style: theme.textTheme.labelLarge,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _formatValue(note.valueByKey(style.key)?.value),
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  String _formatValue(Object? value) {
    if (value == null) return '—';
    if (value is List) return value.join(', ');
    return '$value';
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (_loading) {
      return const Scaffold(body: AppLoadingState(useSkeleton: true));
    }
    if (_error != null || controller == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Libreta inteligente')),
        body: AppErrorState(
          title: 'No se pudo abrir la libreta',
          message: _error ?? 'Error desconocido.',
          onRetry: () {
            setState(() => _loading = true);
            _load();
          },
        ),
      );
    }

    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(
            title: const Text('Libreta inteligente'),
            actions: [
              IconButton(
                key: const ValueKey('notebook_preview_button'),
                tooltip: 'Vista previa y validar',
                onPressed: _saving ? null : _openPreview,
                icon: const Icon(Icons.fact_check_outlined),
              ),
              IconButton(
                tooltip: 'Documento',
                onPressed: _showDocument,
                icon: const Icon(Icons.description_outlined),
              ),
              IconButton(
                tooltip: 'Deshacer',
                onPressed: controller.canUndo ? controller.undo : null,
                icon: const Icon(Icons.undo),
              ),
              IconButton(
                tooltip: 'Rehacer',
                onPressed: controller.canRedo ? controller.redo : null,
                icon: const Icon(Icons.redo),
              ),
              TextButton.icon(
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check, size: 18),
                label: const Text('Guardar'),
              ),
            ],
          ),
          body: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppSpacing.contentMaxWidth,
              ),
              child: CustomScrollView(
                key: const ValueKey('notebook_fragments_list'),
                slivers: [
                  if (_restoredDraft)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.md,
                          AppSpacing.xs,
                          AppSpacing.md,
                          0,
                        ),
                        child: AppInlineBanner(
                          tone: AppBannerTone.info,
                          icon: Icons.restore,
                          message: 'Se restauró la libreta pendiente de guardar.',
                        ),
                      ),
                    ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.md,
                        AppSpacing.xs,
                        AppSpacing.md,
                        0,
                      ),
                      child: TextField(
                        key: const ValueKey('notebook_title_field'),
                        controller: _titleController,
                        decoration: const InputDecoration(
                          labelText: 'Título de la nota',
                        ),
                      ),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: _Legend(
                      styles: _styles.values.toList(growable: false),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.md,
                        AppSpacing.xs,
                        AppSpacing.md,
                        AppSpacing.xs,
                      ),
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(AppSpacing.sm),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              TextField(
                                key: const ValueKey('notebook_paste_field'),
                                controller: _pasteController,
                                minLines: 1,
                                maxLines: 4,
                                decoration: const InputDecoration(
                                  hintText:
                                      'Pega, escribe o dicta el texto libre. '
                                      'Cada línea o párrafo se convertirá en un '
                                      'fragmento asignable.',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  IconButton(
                                    key: const ValueKey(
                                      'notebook_capture_photos_button',
                                    ),
                                    tooltip: 'Capturar fotos (OCR)',
                                    visualDensity: VisualDensity.compact,
                                    onPressed: controller.busy || _ingesting
                                        ? null
                                        : _captureFromPhotos,
                                    icon: const Icon(
                                      Icons.document_scanner_outlined,
                                      size: 20,
                                    ),
                                  ),
                                  IconButton(
                                    key: const ValueKey(
                                      'notebook_import_doc_button',
                                    ),
                                    tooltip: 'Importar PDF/DOCX',
                                    visualDensity: VisualDensity.compact,
                                    onPressed: controller.busy || _ingesting
                                        ? null
                                        : _importDocumentToNotebook,
                                    icon: const Icon(
                                      Icons.upload_file_outlined,
                                      size: 20,
                                    ),
                                  ),
                                  Expanded(
                                    child: Text(
                                      _ingesting
                                          ? (_ingestStageLabel ??
                                              'Procesando…')
                                          : controller.lastMap == null
                                              ? (RagEngineScope.maybeOf(context)
                                                          ?.isProActive ==
                                                      true
                                                  ? 'IA Pro local (e5-small), sin red.'
                                                  : 'Mapeo heurístico local, sin red.')
                                              : '${controller.assignedCount} asignados · '
                                                  '${controller.reviewCount} por revisar · '
                                                  '${controller.lastMap!.latencyMs.toStringAsFixed(1)} ms',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall,
                                    ),
                                  ),
                                  if (_ingesting)
                                    TextButton(
                                      key: const ValueKey(
                                        'notebook_cancel_ingest_button',
                                      ),
                                      onPressed: () => setState(
                                        () => _ingestCancelled = true,
                                      ),
                                      child: const Text('Cancelar'),
                                    )
                                  else ...[
                                    if (_retryLastIngestion != null)
                                      TextButton(
                                        key: const ValueKey(
                                          'notebook_retry_ingest_button',
                                        ),
                                        onPressed: _retryLastIngestion,
                                        child: const Text('Reintentar'),
                                      ),
                                    FilledButton.icon(
                                      key: const ValueKey(
                                        'notebook_analyze_button',
                                      ),
                                      onPressed: controller.busy
                                          ? null
                                          : _analyzePastedText,
                                      icon: const Icon(
                                        Icons.auto_awesome_outlined,
                                      ),
                                      label: const Text('Analizar'),
                                    ),
                                  ],
                                ],
                              ),
                              if (controller.busy || _ingesting) ...[
                                const SizedBox(height: 6),
                                const LinearProgressIndicator(),
                              ],
                                if (controller.error != null) ...[
                                  const SizedBox(height: 8),
                                  AppInlineBanner(
                                    tone: AppBannerTone.error,
                                    message: controller.error!,
                                  ),
                                ],
                                if (DlcScope.maybeOf(context) case final dlc?
                                    when dlc.isSupported) ...[
                                  const SizedBox(height: 8),
                                  SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: Row(
                                      children: [
                                        if (dlc.isProActive) ...[
                                          ActionChip(
                                            key: const ValueKey(
                                              'notebook_cie10_chip',
                                            ),
                                            avatar: const Icon(
                                              Icons.medical_information_outlined,
                                              size: 16,
                                            ),
                                            label: const Text('CIE-10'),
                                            onPressed: _openCie10Sheet,
                                          ),
                                          const SizedBox(width: 6),
                                          ActionChip(
                                            key: const ValueKey(
                                              'notebook_related_history_chip',
                                            ),
                                            avatar: const Icon(
                                              Icons.history_edu_outlined,
                                              size: 16,
                                            ),
                                            label: const Text('Historial'),
                                            onPressed: _openRelatedHistorySheet,
                                          ),
                                          const SizedBox(width: 6),
                                          ActionChip(
                                            key: const ValueKey(
                                              'notebook_rag_guides_chip',
                                            ),
                                            avatar: const Icon(
                                              Icons.menu_book_outlined,
                                              size: 16,
                                            ),
                                            label: const Text('RAG Guías'),
                                            onPressed: _openClinicalRagSheet,
                                          ),
                                        ] else
                                          ActionChip(
                                            key: const ValueKey(
                                              'notebook_activate_pro_chip',
                                            ),
                                            avatar: const Icon(
                                              Icons.auto_awesome_outlined,
                                              size: 16,
                                            ),
                                            label: const Text(
                                              'Activar IA Pro local (CIE-10 + RAG)',
                                            ),
                                            onPressed: _openAiProScreen,
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                        ),
                      ),
                    ),
                  ),
                  if (controller.fragments.isNotEmpty)
                    SliverToBoxAdapter(
                      child: _FilterBar(
                        selected: controller.filter,
                        totalCount: controller.fragments.length,
                        reviewCount: controller.reviewCount,
                        unassignedCount: controller.unassignedCount,
                        onChanged: controller.setFilter,
                      ),
                    ),
                  if (controller.fragments.isEmpty)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: AppEmptyState(
                        icon: Icons.auto_stories_outlined,
                        title: 'Libreta vacía',
                        description:
                            'Pega el texto de una historia o dictado. '
                            'La app lo dividirá en fragmentos y sugerirá '
                            'un campo para cada uno.',
                      ),
                    )
                  else if (controller.filteredFragments.isEmpty)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: AppEmptyState(
                        icon: Icons.verified_outlined,
                        title: 'Nada pendiente en este filtro',
                        description:
                            'Todos los fragmentos de esta vista ya '
                            'fueron revisados o asignados.',
                      ),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.md,
                        2,
                        AppSpacing.md,
                        AppSpacing.xl,
                      ),
                      sliver: SliverList.builder(
                        itemCount: controller.filteredFragments.length,
                        itemBuilder: (context, index) {
                          final fragment = controller.filteredFragments[index];
                          final style = _styles[fragment.fieldKey ?? ''];
                          final suggestion = controller.suggestionFor(
                            fragment.id,
                          );
                          final needsReview =
                              controller.fragmentNeedsReview(fragment);
                          final canAccept = needsReview &&
                              (fragment.fieldKey != null ||
                                  suggestion?.fieldKey != null);
                          return RepaintBoundary(
                            child: _FragmentTile(
                              fragment: fragment,
                              style: style,
                              suggestedStyle:
                                  _styles[suggestion?.fieldKey ?? ''],
                              provenanceLabel: controller.provenanceLabelFor(
                                fragment,
                              ),
                              isServerProvenance:
                                  controller.isServerProvenance(fragment.id),
                              confidence: controller.confidenceFor(fragment),
                              needsReview: needsReview,
                              isManual: controller.isManual(fragment.id),
                              onTap: () => _reassign(fragment),
                              onAccept: canAccept
                                  ? () =>
                                      controller.acceptSuggestion(fragment.id)
                                  : null,
                              onEdit: () => _editFragmentText(fragment),
                              onDiscard: () => _discardFragment(fragment),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.styles});

  final List<FieldStyle> styles;

  @override
  Widget build(BuildContext context) {
    if (styles.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 34,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        itemCount: styles.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, index) {
          final style = styles[index];
          return Center(
            child: Chip(
              visualDensity: const VisualDensity(horizontal: -2, vertical: -4),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              avatar: Icon(style.icon, size: 14, color: style.color),
              label: Text(style.label),
              side: BorderSide(color: style.color.withValues(alpha: 0.45)),
            ),
          );
        },
      ),
    );
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({
    required this.selected,
    required this.totalCount,
    required this.reviewCount,
    required this.unassignedCount,
    required this.onChanged,
  });

  final NotebookFragmentFilter selected;
  final int totalCount;
  final int reviewCount;
  final int unassignedCount;
  final ValueChanged<NotebookFragmentFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 32,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        children: [
          ChoiceChip(
            key: const ValueKey('notebook_filter_all'),
            visualDensity: const VisualDensity(horizontal: -2, vertical: -4),
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            label: Text('Todos ($totalCount)'),
            selected: selected == NotebookFragmentFilter.all,
            onSelected: (_) => onChanged(NotebookFragmentFilter.all),
          ),
          const SizedBox(width: 6),
          ChoiceChip(
            key: const ValueKey('notebook_filter_review'),
            visualDensity: const VisualDensity(horizontal: -2, vertical: -4),
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            label: Text('Por revisar ($reviewCount)'),
            selected: selected == NotebookFragmentFilter.needsReview,
            onSelected: (_) => onChanged(NotebookFragmentFilter.needsReview),
          ),
          const SizedBox(width: 6),
          ChoiceChip(
            key: const ValueKey('notebook_filter_unassigned'),
            visualDensity: const VisualDensity(horizontal: -2, vertical: -4),
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            label: Text('Sin asignar ($unassignedCount)'),
            selected: selected == NotebookFragmentFilter.unassigned,
            onSelected: (_) => onChanged(NotebookFragmentFilter.unassigned),
          ),
        ],
      ),
    );
  }
}

class _FragmentTile extends StatelessWidget {
  const _FragmentTile({
    required this.fragment,
    required this.style,
    required this.suggestedStyle,
    required this.provenanceLabel,
    required this.isServerProvenance,
    required this.confidence,
    required this.needsReview,
    required this.isManual,
    required this.onTap,
    required this.onAccept,
    required this.onEdit,
    required this.onDiscard,
  });

  final NoteFragment fragment;
  final FieldStyle? style;
  final FieldStyle? suggestedStyle;
  final String provenanceLabel;
  final bool isServerProvenance;
  final double confidence;
  final bool needsReview;
  final bool isManual;
  final VoidCallback onTap;
  final VoidCallback? onAccept;
  final VoidCallback onEdit;
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = style?.color ?? theme.colorScheme.outline;
    final confidenceLabel = confidence <= 0
        ? 'Sin asignar'
        : isManual
            ? 'Confirmado'
            : confidence >= FieldMapSuggestion.reviewThreshold
                ? 'Confianza ${(confidence * 100).round()}%'
                : 'Revisar ${(confidence * 100).round()}%';
    final semanticField = style?.label ?? 'sin asignar';
    return Semantics(
      container: true,
      label: 'Fragmento ($provenanceLabel) asignado a $semanticField. '
          '$confidenceLabel. ${fragment.text}',
      child: Card(
        margin: const EdgeInsets.only(bottom: AppSpacing.xs + 2),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: accent, width: 6),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.xs,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _FieldBadge(style: style),
                            _ConfidenceBadge(
                              label: confidenceLabel,
                              color: needsReview
                                  ? theme.colorScheme.error
                                  : theme.colorScheme.primary,
                              icon: isManual
                                  ? Icons.check_circle_outline
                                  : needsReview
                                      ? Icons.rate_review_outlined
                                      : Icons.verified_outlined,
                            ),
                            _ProvenanceBadge(
                              label: provenanceLabel,
                              isServer: isServerProvenance,
                            ),
                            if (suggestedStyle != null &&
                                suggestedStyle!.key != fragment.fieldKey)
                              Text(
                                'Sugerido: ${suggestedStyle!.label}',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (onAccept != null)
                        IconButton(
                          key: ValueKey('fragment_accept_${fragment.id}'),
                          tooltip: 'Aceptar sugerencia',
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints(
                            minWidth: 26,
                            minHeight: 26,
                          ),
                          padding: EdgeInsets.zero,
                          color: theme.colorScheme.primary,
                          onPressed: onAccept,
                          icon: const Icon(Icons.check_circle_outline, size: 17),
                        ),
                      IconButton(
                        key: ValueKey('fragment_edit_${fragment.id}'),
                        tooltip: 'Editar fragmento',
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints(
                          minWidth: 26,
                          minHeight: 26,
                        ),
                        padding: EdgeInsets.zero,
                        onPressed: onEdit,
                        icon: const Icon(Icons.edit_outlined, size: 16),
                      ),
                      IconButton(
                        key: ValueKey('fragment_discard_${fragment.id}'),
                        tooltip: 'Descartar fragmento',
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints(
                          minWidth: 26,
                          minHeight: 26,
                        ),
                        padding: EdgeInsets.zero,
                        color: theme.colorScheme.error,
                        onPressed: onDiscard,
                        icon: const Icon(Icons.delete_outline, size: 16),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    fragment.text,
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.25),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EditFragmentDialog extends StatefulWidget {
  const _EditFragmentDialog({required this.initialText});

  final String initialText;

  @override
  State<_EditFragmentDialog> createState() => _EditFragmentDialogState();
}

class _EditFragmentDialogState extends State<_EditFragmentDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Editar fragmento'),
      content: TextField(
        key: const ValueKey('fragment_edit_text_field'),
        controller: _controller,
        minLines: 2,
        maxLines: 6,
        autofocus: true,
        decoration: const InputDecoration(
          hintText: 'Corrige errores de OCR o ajusta el texto clínico.',
          border: OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          key: const ValueKey('fragment_edit_save_button'),
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: const Text('Aplicar'),
        ),
      ],
    );
  }
}

class _ProvenanceBadge extends StatelessWidget {
  const _ProvenanceBadge({
    required this.label,
    required this.isServer,
  });

  final String label;
  final bool isServer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = isServer
        ? theme.colorScheme.tertiary
        : theme.colorScheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isServer ? Icons.cloud_outlined : Icons.phone_android_outlined,
            size: 12,
            color: color,
          ),
          const SizedBox(width: 3),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(color: color),
          ),
        ],
      ),
    );
  }
}

class _FieldBadge extends StatelessWidget {
  const _FieldBadge({required this.style});

  final FieldStyle? style;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (style == null) {
      return Chip(
        visualDensity: VisualDensity.compact,
        avatar: const Icon(Icons.help_outline, size: 14),
        label: const Text('Sin asignar'),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: style!.color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: style!.color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(style!.icon, size: 14, color: style!.color),
          const SizedBox(width: 4),
          Text(
            style!.label,
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _ConfidenceBadge extends StatelessWidget {
  const _ConfidenceBadge({
    required this.label,
    required this.color,
    required this.icon,
  });

  final String label;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 3),
          Text(
            label,
            style: Theme.of(context)
                .textTheme
                .labelSmall
                ?.copyWith(color: color, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _FieldPickerSheet extends StatelessWidget {
  const _FieldPickerSheet({
    required this.styles,
    required this.currentField,
    required this.suggestedField,
  });

  static const String unassigned = '__unassigned__';

  final Map<String, FieldStyle> styles;
  final String? currentField;
  final String? suggestedField;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          const ListTile(
            title: Text('Asignar fragmento a un campo'),
            subtitle: Text(
              'El documento se actualiza al instante. Usa la etiqueta y el '
              'icono, no solo el color.',
            ),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.block_outlined),
            title: const Text('Sin asignar'),
            trailing: currentField == null
                ? const Icon(Icons.check)
                : null,
            onTap: () => Navigator.of(context).pop(unassigned),
          ),
          for (final style in styles.values)
            ListTile(
              leading: Icon(style.icon, color: style.color),
              title: Text(style.label),
              subtitle: style.key == suggestedField
                  ? const Text('Sugerido por el mapeo')
                  : null,
              trailing: currentField == style.key
                  ? const Icon(Icons.check)
                  : null,
              onTap: () => Navigator.of(context).pop(style.key),
            ),
        ],
      ),
    );
  }
}

class _Cie10SuggestionsSheet extends StatefulWidget {
  const _Cie10SuggestionsSheet({
    required this.engine,
    required this.initialText,
    required this.onSelectCode,
  });

  final OfflineRagEngine engine;
  final String initialText;
  final Future<void> Function(Cie10Suggestion suggestion) onSelectCode;

  @override
  State<_Cie10SuggestionsSheet> createState() => _Cie10SuggestionsSheetState();
}

class _Cie10SuggestionsSheetState extends State<_Cie10SuggestionsSheet> {
  late final TextEditingController _queryController;
  List<Cie10Suggestion> _results = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController(text: widget.initialText);
    _search();
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.engine.suggestCie10(_queryController.text);
      if (!mounted) return;
      setState(() {
        _results = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudieron calcular sugerencias CIE-10: $e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            MediaQuery.viewInsetsOf(context).bottom + 16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Sugerencias CIE-10 (offline)', style: theme.textTheme.titleLarge),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _queryController,
                      maxLines: 2,
                      minLines: 1,
                      decoration: const InputDecoration(
                        labelText: 'Texto clínico',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _loading ? null : _search,
                    icon: const Icon(Icons.search),
                    tooltip: 'Buscar CIE-10',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null)
                AppInlineBanner(tone: AppBannerTone.error, message: _error!)
              else if (_results.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'No se encontraron códigos CIE-10 por encima del umbral clínico (0.84).',
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _results.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final item = _results[i];
                      return ListTile(
                        leading: CircleAvatar(
                          radius: 22,
                          child: Text(
                            item.code,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        title: Text(item.description),
                        subtitle: Text(
                          'Similitud ${(item.score * 100).toStringAsFixed(0)} %'
                          '${item.matchedFts ? ' · coincidencia léxica' : ''}',
                        ),
                        trailing: const Icon(Icons.add_circle_outline),
                        onTap: () => widget.onSelectCode(item),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RelatedHistorySheet extends StatefulWidget {
  const _RelatedHistorySheet({
    required this.engine,
    required this.noteRepository,
    required this.patientId,
    required this.currentNoteId,
    required this.queryText,
  });

  final OfflineRagEngine engine;
  final NoteRepository noteRepository;
  final String patientId;
  final String currentNoteId;
  final String queryText;

  @override
  State<_RelatedHistorySheet> createState() => _RelatedHistorySheetState();
}

class _RelatedHistorySheetState extends State<_RelatedHistorySheet> {
  List<RelatedNoteMatch> _matches = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final past = await widget.noteRepository.listNotes(
        patientId: widget.patientId,
      );
      final matches = await widget.engine.findRelatedPatientNotes(
        queryText: widget.queryText,
        pastNotes: past,
        excludeNoteId: widget.currentNoteId,
      );
      if (!mounted) return;
      setState(() {
        _matches = matches;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo analizar el historial del paciente: $e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.75,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Historias relacionadas del paciente',
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null)
                AppInlineBanner(tone: AppBannerTone.error, message: _error!)
              else if (_matches.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'No hay notas previas del mismo paciente que superen el umbral de relación clínica.',
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _matches.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final m = _matches[i];
                      final date =
                          m.note.updatedAt.toLocal().toIso8601String().split('T').first;
                      return ListTile(
                        leading: const Icon(Icons.history_edu_outlined),
                        title: Text(m.note.title),
                        subtitle: Text(
                          '$date · similitud ${(m.score * 100).toStringAsFixed(0)} %\n${m.excerpt}',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ClinicalRagSheet extends StatefulWidget {
  const _ClinicalRagSheet({
    required this.engine,
    required this.initialQuery,
  });

  final OfflineRagEngine engine;
  final String initialQuery;

  @override
  State<_ClinicalRagSheet> createState() => _ClinicalRagSheetState();
}

class _ClinicalRagSheetState extends State<_ClinicalRagSheet> {
  late final TextEditingController _controller;
  ClinicalRagAnswer? _answer;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialQuery);
    if (widget.initialQuery.trim().isNotEmpty) {
      _run();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final q = _controller.text.trim();
    if (q.isEmpty || _loading) return;
    setState(() {
      _loading = true;
      _answer = null;
    });
    final res = await widget.engine.queryClinicalRag(q);
    if (!mounted) return;
    setState(() {
      _answer = res;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            MediaQuery.viewInsetsOf(context).bottom + 16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Guías clínicas RAG (offline)', style: theme.textTheme.titleLarge),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _run(),
                      decoration: const InputDecoration(
                        hintText: 'Consulta guías clínicas locales...',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _loading ? null : _run,
                    icon: const Icon(Icons.search),
                    tooltip: 'Consultar RAG',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_answer != null && _answer!.abstained)
                AppInlineBanner(
                  tone: AppBannerTone.warning,
                  icon: Icons.shield_outlined,
                  message: _answer!.abstentionReason ??
                      'Sin evidencia suficiente en las guías locales.',
                )
              else if (_answer != null)
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _answer!.citations.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, i) {
                      final c = _answer!.citations[i];
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${c.sourceFile} · ${c.pageLabel} · '
                              'sim ${(c.cosine * 100).toStringAsFixed(0)} %',
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: scheme.primary,
                              ),
                            ),
                            if (c.section.isNotEmpty)
                              Text(
                                c.section,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            const SizedBox(height: 6),
                            Text(
                              c.summary.isNotEmpty ? c.summary : c.text,
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
