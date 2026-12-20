import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../ai/field_mapping.dart';
import '../../ai/rag/offline_rag_engine.dart';
import '../../app/router/app_routes.dart';
import '../../app/state/app_scope.dart';
import '../../design_system/design_system.dart';
import '../../patients/models/patient.dart';
import '../../platform/storage/clinical_storage.dart';
import '../../templates/models/template_models.dart';
import '../../templates/registry/template_registry.dart';
import '../capture/page_train/page_train_models.dart';
import '../import/document_import_models.dart';
import '../import/document_import_sheet.dart';
import '../import/document_importer_factory.dart';
import 'clinical_text_normalizer.dart';
import 'notepad_document_preview_screen.dart';
import 'smart_notepad_controller.dart';

/// Bloc de notas clínico libre con resaltado inline por campo de plantilla,
/// creación dinámica de resaltadores, subrayado azul CIE-10 y burbuja de fotos/archivos.
class SmartNotepadScreen extends StatefulWidget {
  const SmartNotepadScreen({
    super.key,
    this.noteId,
    this.templateId,
    this.patientId,
    this.initialTitle,
    this.initialText,
    this.onCapturePhotos,
    this.onImportDocument,
  });

  final String? noteId;
  final String? templateId;
  final String? patientId;
  final String? initialTitle;
  final String? initialText;
  final Future<PageTrainResult?> Function(BuildContext context)?
      onCapturePhotos;
  final Future<ImportedDocument?> Function(BuildContext context)?
      onImportDocument;

  @override
  State<SmartNotepadScreen> createState() => _SmartNotepadScreenState();
}

class _SmartNotepadScreenState extends State<SmartNotepadScreen> {
  final _titleController = TextEditingController();
  final _editorFocus = FocusNode();
  Timer? _autoMapDebounce;

  SmartNotepadController? _controller;
  NoteRepository? _noteRepository;
  NoteDraftStore? _draftStore;
  String _patientId = kPlaceholderPatientId;
  String? _loadedNoteId;
  bool _loading = true;
  bool _brushMode = false;
  String? _error;
  List<Template> _availableTemplates = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _autoMapDebounce?.cancel();
    _titleController.dispose();
    _editorFocus.dispose();
    _controller?.removeListener(_onControllerChanged);
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final storage = StorageScope.maybeOf(context);
    final ragEngine = RagEngineScope.maybeOf(context);
    final registry = storage?.templateRegistry;
    final noteRepo = storage?.noteRepository;

    if (storage == null ||
        !storage.isReady ||
        registry == null ||
        noteRepo == null) {
      if (!mounted) return;
      setState(() {
        _error = 'El almacenamiento local cifrado no está disponible.';
        _loading = false;
      });
      return;
    }

    try {
      _availableTemplates = registry.all();
      TemplateVersion? version;
      var initialText = widget.initialText ?? '';
      var initialSpans = <HighlightSpan>[];
      var title = widget.initialTitle ?? '';
      var patientId = widget.patientId ?? kPlaceholderPatientId;

      if (widget.noteId != null) {
        final bundle = await noteRepo.getNoteWithFragments(widget.noteId!);
        if (bundle == null) {
          throw StateError('La nota ya no existe.');
        }
        _loadedNoteId = bundle.note.id;
        patientId = bundle.note.patientId;
        title = bundle.note.title;
        version = await storage.getTemplateVersion(
              bundle.note.templateId,
              bundle.note.templateVersion,
            ) ??
            registry.byId(bundle.note.templateId)?.activeVersion;

        if (bundle.fragments.isNotEmpty) {
          final buf = StringBuffer();
          for (var i = 0; i < bundle.fragments.length; i++) {
            final f = bundle.fragments[i];
            if (f.isDeleted || f.text.trim().isEmpty) continue;
            if (buf.isNotEmpty) buf.writeln();
            final start = buf.length;
            buf.write(f.text.trim());
            final end = buf.length;
            if (f.fieldKey != null) {
              initialSpans.add(
                HighlightSpan(
                  start: start,
                  end: end,
                  fieldKey: f.fieldKey!,
                  isManual: true,
                  source: f.source,
                ),
              );
            }
          }
          initialText = buf.toString();
        } else if (bundle.note.values.isNotEmpty) {
          final buf = StringBuffer();
          for (final v in bundle.note.values) {
            final txt = v.value is List
                ? (v.value as List).join(', ')
                : '${v.value ?? ''}'.trim();
            if (txt.isEmpty) continue;
            if (buf.isNotEmpty) buf.writeln();
            final start = buf.length;
            buf.write(txt);
            initialSpans.add(
              HighlightSpan(
                start: start,
                end: buf.length,
                fieldKey: v.fieldKey,
                isManual: true,
              ),
            );
          }
          initialText = buf.toString();
        }
      } else {
        version = _resolveTemplate(registry);
        if (title.trim().isEmpty && version != null) {
          final dateStr =
              DateTime.now().toLocal().toIso8601String().split('T').first;
          title = '${version.title} — $dateStr';
        }
      }

      if (version == null) {
        throw StateError('No se encontró una plantilla válida.');
      }

      final controller = SmartNotepadController(
        template: version,
        initialText: initialText,
        initialSpans: initialSpans,
      );
      controller.addListener(_onControllerChanged);

      _noteRepository = noteRepo;
      _draftStore = storage.noteDraftStore;
      _patientId = patientId;
      _titleController.text = title;

      if (!mounted) return;
      setState(() {
        _controller = controller;
        _loading = false;
      });

      if (initialText.trim().isNotEmpty && initialSpans.isEmpty) {
        await _runAnalyze(ragEngine: ragEngine);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo abrir el bloc de notas: $e';
        _loading = false;
      });
    }
  }

  TemplateVersion? _resolveTemplate(TemplateRegistry registry) {
    final id = widget.templateId;
    if (id != null && id.isNotEmpty) {
      final tpl = registry.byId(id);
      if (tpl != null) return tpl.activeVersion;
    }
    final all = registry.all();
    return all.isEmpty ? null : all.first.activeVersion;
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  void _onTextTyped(String _) {
    _autoMapDebounce?.cancel();
    _autoMapDebounce = Timer(const Duration(milliseconds: 900), () {
      if (!mounted) return;
      _runAnalyze(ragEngine: RagEngineScope.maybeOf(context), quiet: true);
    });
  }

  Future<void> _runAnalyze({
    OfflineRagEngine? ragEngine,
    bool quiet = false,
  }) async {
    final controller = _controller;
    if (controller == null) return;
    final engine = ragEngine ?? RagEngineScope.maybeOf(context);
    final backend =
        engine?.activeFieldMapBackend() ?? const HeuristicFieldMapBackend();
    await controller.runAutoMap(backend: backend);
    if (engine != null && engine.isProActive) {
      await controller.scanCie10Terms(engine);
    }
    if (!quiet && mounted) {
      _showSnack(
        engine?.isProActive == true
            ? 'Resaltado actualizado con IA Pro local (e5-small + CIE-10).'
            : 'Resaltado actualizado con mapeo heurístico local.',
      );
    }
  }

  Future<void> _capturePhotosIntoNotepad() async {
    final controller = _controller;
    if (controller == null) return;

    final result = widget.onCapturePhotos != null
        ? await widget.onCapturePhotos!(context)
        : await Navigator.of(context).pushNamed<PageTrainResult>(
            AppRoutes.pageTrain,
          );
    if (result == null || !mounted) return;

    final buffer = StringBuffer();
    for (final page in result.pages) {
      final txt = page.text.trim();
      if (txt.isEmpty) continue;
      if (buffer.isNotEmpty) buffer.writeln();
      buffer.write(txt);
    }
    if (buffer.isEmpty) {
      _showSnack('No se detectó texto legible en las fotos.');
      return;
    }

    controller.appendOrInsertText(
      ClinicalTextNormalizer.normalize(buffer.toString()),
    );
    await _runAnalyze(ragEngine: RagEngineScope.maybeOf(context));
  }

  Future<void> _importDocumentIntoNotepad() async {
    final controller = _controller;
    if (controller == null) return;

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

    final extracted = document.text.trim();
    if (extracted.isEmpty) {
      _showSnack('El archivo no contiene texto legible.');
      return;
    }

    final wasEmpty = controller.text.trim().isEmpty;
    final detected = _detectTemplateForText(extracted);
    if (detected != null && detected.id != controller.template.templateId) {
      await _switchToTemplate(detected, remapNow: false);
    } else if (detected == null && wasEmpty && _availableTemplates.length > 1) {
      final chosen = await _showTemplatePickerSheet(
        title: 'Elige la plantilla para este documento',
      );
      if (chosen != null && chosen.id != controller.template.templateId) {
        await _switchToTemplate(chosen, remapNow: false);
      }
    }
    if (!mounted) return;

    controller.appendOrInsertText(
      ClinicalTextNormalizer.normalize(extracted),
    );
    await _runAnalyze(ragEngine: RagEngineScope.maybeOf(context));
  }

  Future<void> _normalizeNotepadText() async {
    final controller = _controller;
    if (controller == null || controller.text.trim().isEmpty) return;
    final normalized = ClinicalTextNormalizer.normalize(controller.text);
    if (normalized == controller.text) {
      _showSnack('El texto ya tiene formato normalizado.');
      return;
    }
    controller.text = normalized;
    await _runAnalyze(ragEngine: RagEngineScope.maybeOf(context), quiet: true);
    if (mounted) {
      _showSnack('Mayúsculas y formato normalizados.');
    }
  }

  Template? _detectTemplateForText(String text) {
    if (_availableTemplates.isEmpty) return null;
    final upper = text.toUpperCase();
    final isIngreso = upper.contains('RESUMEN DE INGRESO') ||
        upper.contains('EXAMEN FUNCIONAL') ||
        (upper.contains('ANTECEDENTES PERSONALES') &&
            upper.contains('PLAN DE TRABAJO')) ||
        (upper.contains('SE TRATA DE PACIENTE') &&
            upper.contains('EXAMEN F'));
    if (isIngreso) {
      for (final tpl in _availableTemplates) {
        final slug = (tpl.slug ?? '').toLowerCase();
        final title = (tpl.activeVersion?.title ?? '').toLowerCase();
        if (slug == 'ingreso' || title.contains('ingreso')) return tpl;
      }
    }
    if (upper.contains('NOTA DE EVOLUCI') ||
        (upper.contains('SUBJETIVO') && upper.contains('OBJETIVO'))) {
      for (final tpl in _availableTemplates) {
        final slug = (tpl.slug ?? '').toLowerCase();
        final title = (tpl.activeVersion?.title ?? '').toLowerCase();
        if (slug == 'evolucion' ||
            slug == 'soap' ||
            title.contains('evoluci') ||
            title.contains('soap')) {
          return tpl;
        }
      }
    }
    return null;
  }

  Future<Template?> _showTemplatePickerSheet({
    String title = 'Cambiar plantilla',
  }) async {
    if (_availableTemplates.isEmpty) return null;
    final currentId = _controller?.template.templateId;
    return showModalBottomSheet<Template>(
      context: context,
      showDragHandle: true,
      builder: (sheetCtx) {
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.md,
                  0,
                  AppSpacing.md,
                  AppSpacing.xs,
                ),
                child: Text(
                  title,
                  style: Theme.of(sheetCtx).textTheme.titleMedium,
                ),
              ),
              const Divider(height: 1),
              for (final tpl in _availableTemplates)
                ListTile(
                  leading: Icon(
                    tpl.id == currentId
                        ? Icons.check_circle
                        : Icons.description_outlined,
                    color: tpl.id == currentId
                        ? Theme.of(sheetCtx).colorScheme.primary
                        : null,
                  ),
                  title: Text(tpl.activeVersion?.title ?? tpl.id),
                  subtitle: tpl.activeVersion?.description != null
                      ? Text(
                          tpl.activeVersion!.description!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        )
                      : null,
                  onTap: () => Navigator.of(sheetCtx).pop(tpl),
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _pickAndSwitchTemplate() async {
    final chosen = await _showTemplatePickerSheet();
    if (chosen == null || !mounted) return;
    await _switchToTemplate(chosen, remapNow: true);
  }

  Future<void> _switchToTemplate(
    Template tpl, {
    required bool remapNow,
  }) async {
    final controller = _controller;
    final version = tpl.activeVersion;
    if (controller == null || version == null) return;
    final prevTitle = controller.template.title;
    final ragEngine = RagEngineScope.maybeOf(context);
    final backend =
        ragEngine?.activeFieldMapBackend() ?? const HeuristicFieldMapBackend();

    await controller.switchTemplate(version, backend: backend);
    if (!mounted) return;
    if (remapNow && ragEngine != null && ragEngine.isProActive) {
      await controller.scanCie10Terms(ragEngine);
      if (!mounted) return;
    }
    if (_titleController.text.startsWith('$prevTitle —')) {
      _titleController.text =
          _titleController.text.replaceFirst('$prevTitle —', '${version.title} —');
    }
    setState(() {});
  }

  Future<void> _deleteCurrentNote() async {
    final repo = _noteRepository;
    final noteId = _loadedNoteId ?? widget.noteId;
    if (repo == null || noteId == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('¿Eliminar nota clínica?'),
        content: const Text(
          'La nota se moverá a la papelera y podrás deshacerlo desde la lista.',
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
    if (confirmed != true || !mounted) return;
    await repo.softDeleteNote(noteId);
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  Future<void> _onHighlighterTapped(NotepadHighlighter h) async {
    final controller = _controller;
    if (controller == null) return;
    final ragEngine = RagEngineScope.maybeOf(context);

    final sel = controller.selection;
    final hasSelectionOrCursor =
        sel.isValid && controller.text.trim().isNotEmpty;
    if (hasSelectionOrCursor) {
      await controller.assignSelectionToField(h.fieldKey, ragEngine: ragEngine);
    } else {
      controller.setActiveFieldKey(h.fieldKey);
    }
  }

  Future<void> _clearSelectionHighlight() async {
    final controller = _controller;
    if (controller == null) return;
    await controller.assignSelectionToField(null);
  }

  Future<void> _openCreateHighlighterDialog() async {
    final controller = _controller;
    if (controller == null) return;
    final ragEngine = RagEngineScope.maybeOf(context);

    final sel = controller.selection;
    final prefilledAnchor = sel.isValid && !sel.isCollapsed
        ? controller.text
            .substring(
              sel.start.clamp(0, controller.text.length),
              sel.end.clamp(0, controller.text.length),
            )
            .trim()
        : '';

    final created = await showDialog<
        ({String label, Color color, List<String> anchors})>(
      context: context,
      builder: (_) => _CreateHighlighterDialog(
        availableColors: controller.availableColorsForNewHighlighter(),
        initialAnchor: prefilledAnchor,
      ),
    );
    if (created == null || !mounted) return;

    await controller.addCustomHighlighter(
      label: created.label,
      color: created.color,
      anchors: created.anchors,
      ragEngine: ragEngine,
    );
    if (controller.text.trim().isNotEmpty) {
      await _runAnalyze(ragEngine: ragEngine, quiet: true);
    }
  }

  Future<void> _handleEditorTap() async {
    final controller = _controller;
    if (controller == null) return;
    final offset = controller.selection.baseOffset;
    if (offset < 0) return;

    if (_brushMode && controller.activeFieldKey != null) {
      await controller.assignSelectionToField(
        controller.activeFieldKey,
        ragEngine: RagEngineScope.maybeOf(context),
      );
      return;
    }

    if (!controller.showHighlights) return;
    final cieSpan = controller.cie10AtOffset(offset);
    if (cieSpan != null && cieSpan.suggestions.isNotEmpty) {
      await _showCie10ReplaceSheet(cieSpan);
    }
  }

  Future<void> _showCie10ReplaceSheet(Cie10UnderlineSpan span) async {
    final controller = _controller;
    if (controller == null) return;

    final chosen = await showModalBottomSheet<Cie10Suggestion>(
      context: context,
      showDragHandle: true,
      builder: (sheetCtx) {
        final theme = Theme.of(sheetCtx);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Reemplazar por término CIE-10',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Texto detectado: "${span.rawTerm}"',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                for (final s in span.suggestions)
                  ListTile(
                    leading: CircleAvatar(
                      radius: 20,
                      child: Text(
                        s.code,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    title: Text(s.description),
                    subtitle: Text(
                      'Similitud ${(s.score * 100).toStringAsFixed(0)} %',
                    ),
                    onTap: () => Navigator.of(sheetCtx).pop(s),
                  ),
              ],
            ),
          ),
        );
      },
    );

    if (chosen != null && mounted) {
      controller.replaceCie10Span(span, chosen);
    }
  }

  Future<void> _continueToDocumentPreview() async {
    final controller = _controller;
    final repo = _noteRepository;
    if (controller == null || repo == null) return;

    // Asegurar que lo último escrito quede clasificado antes de pasar a la hoja.
    if (controller.text.trim().isNotEmpty && controller.spans.isEmpty) {
      await _runAnalyze(ragEngine: RagEngineScope.maybeOf(context), quiet: true);
      if (!mounted) return;
    }

    final sections = controller.buildOrderedDocumentSections();
    final patientName = ActivePatientScope.maybeOf(context)?.patient?.displayName;

    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => NotepadDocumentPreviewScreen(
          title: _titleController.text.trim().isEmpty
              ? controller.template.title
              : _titleController.text.trim(),
          templateTitle: controller.template.title,
          patientName: patientName,
          sections: sections,
          onSaveNote: (status) async {
            final bundle = controller.buildNoteBundle(
              existingNoteId: _loadedNoteId,
              title: _titleController.text,
              patientId: _patientId,
              status: status,
            );
            await repo.saveNoteWithFragments(
              bundle.note,
              bundle.fragments,
            );
            await _draftStore?.clearDraft();
            _loadedNoteId = bundle.note.id;
          },
        ),
      ),
    );

    if (saved == true && mounted) {
      Navigator.of(context).pop(true);
    }
  }

  Future<void> _showImportOptionsSheet() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetCtx) {
        final theme = Theme.of(sheetCtx);
        final scheme = theme.colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              0,
              AppSpacing.md,
              AppSpacing.md,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Importar a esta nota',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        key: const ValueKey('smart_notepad_import_photos_option'),
                        borderRadius: AppRadius.mdAll,
                        onTap: () => Navigator.of(sheetCtx).pop('photos'),
                        child: Container(
                          padding: const EdgeInsets.all(AppSpacing.md),
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerLow,
                            borderRadius: AppRadius.mdAll,
                            border: Border.all(color: scheme.outlineVariant),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.add_a_photo_outlined,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: AppSpacing.xs + 2),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Desde fotos',
                                      style: theme.textTheme.labelLarge,
                                    ),
                                    Text(
                                      'Escanear OCR',
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: scheme.onSurfaceVariant,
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
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: InkWell(
                        key: const ValueKey('smart_notepad_import_doc_option'),
                        borderRadius: AppRadius.mdAll,
                        onTap: () => Navigator.of(sheetCtx).pop('document'),
                        child: Container(
                          padding: const EdgeInsets.all(AppSpacing.md),
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerLow,
                            borderRadius: AppRadius.mdAll,
                            border: Border.all(color: scheme.outlineVariant),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.upload_file_outlined,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: AppSpacing.xs + 2),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Documento',
                                      style: theme.textTheme.labelLarge,
                                    ),
                                    Text(
                                      'PDF / DOCX',
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: scheme.onSurfaceVariant,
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
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );

    if (!mounted || choice == null) return;
    if (choice == 'photos') {
      await _capturePhotosIntoNotepad();
    } else if (choice == 'document') {
      await _importDocumentIntoNotepad();
    }
  }

  void _showSnack(String message) {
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
        appBar: AppBar(title: const Text('Nueva nota')),
        body: AppErrorState(
          title: 'No se pudo abrir el bloc de notas',
          message: _error ?? 'Error desconocido.',
          onRetry: () {
            setState(() => _loading = true);
            _load();
          },
        ),
      );
    }

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dlc = DlcScope.maybeOf(context);
    final cursorOffset = controller.selection.baseOffset;
    final currentSpan =
        cursorOffset >= 0 ? controller.spanAtOffset(cursorOffset) : null;
    final currentCie =
        cursorOffset >= 0 ? controller.cie10AtOffset(cursorOffset) : null;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: const SizedBox.shrink(),
        actions: [
          IconButton(
            key: const ValueKey('smart_notepad_normalize_case'),
            tooltip: 'Normalizar mayúsculas y formato',
            onPressed: _normalizeNotepadText,
            icon: const Icon(Icons.text_fields_rounded),
          ),
          IconButton(
            key: const ValueKey('smart_notepad_toggle_highlights'),
            tooltip: controller.showHighlights
                ? 'Ocultar subrayados'
                : 'Mostrar subrayados',
            onPressed: controller.toggleHighlights,
            icon: Icon(
              controller.showHighlights
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
            ),
          ),
          IconButton(
            key: const ValueKey('smart_notepad_analyze_button'),
            tooltip: 'Auto-subrayar con IA',
            onPressed: controller.analyzing
                ? null
                : () => _runAnalyze(ragEngine: RagEngineScope.maybeOf(context)),
            icon: controller.analyzing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.auto_awesome_outlined),
          ),
          if (_loadedNoteId != null || widget.noteId != null)
            IconButton(
              key: const ValueKey('smart_notepad_delete_button'),
              tooltip: 'Eliminar',
              onPressed: _deleteCurrentNote,
              icon: const Icon(Icons.delete_outline),
            ),
          FilledButton(
            key: const ValueKey('smart_notepad_continue_button'),
            onPressed: _continueToDocumentPreview,
            child: const Text('Continuar'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              // --- Cabecera fija: Selector de tipo de nota + modo Redactar/Pincel ---
              TextFieldTapRegion(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    border: Border(
                      bottom: BorderSide(color: scheme.outlineVariant),
                    ),
                  ),
                  child: Row(
                    children: [
                      Flexible(
                        child: ActionChip(
                          key: const ValueKey('smart_notepad_template_chip'),
                          backgroundColor: scheme.primaryContainer,
                          side: BorderSide.none,
                          label: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  'Tipo: ${controller.template.title}',
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: scheme.onPrimaryContainer,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              if (_availableTemplates.length > 1) ...[
                                const SizedBox(width: 2),
                                Icon(
                                  Icons.arrow_drop_down,
                                  size: 18,
                                  color: scheme.onPrimaryContainer,
                                ),
                              ],
                            ],
                          ),
                          onPressed: _availableTemplates.length > 1
                              ? _pickAndSwitchTemplate
                              : null,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      FilterChip(
                        key: const ValueKey('highlighter_brush_mode'),
                        selected: _brushMode,
                        showCheckmark: false,
                        avatar: Icon(
                          _brushMode ? Icons.brush : Icons.edit_outlined,
                          size: 16,
                        ),
                        label: Text(
                          _brushMode ? 'Pincel' : 'Redactar',
                          style: theme.textTheme.labelMedium,
                        ),
                        onSelected: (v) => setState(() => _brushMode = v),
                      ),
                    ],
                  ),
                ),
              ),

              // --- Barra superior de resaltadores por campo (TextFieldTapRegion preserva selección) ---
              TextFieldTapRegion(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    border: Border(
                      bottom: BorderSide(color: scheme.outlineVariant),
                    ),
                  ),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final h in controller.highlighters) ...[
                          FilterChip(
                            key: ValueKey('highlighter_${h.fieldKey}'),
                            selected: controller.activeFieldKey == h.fieldKey,
                            showCheckmark: false,
                            avatar: CircleAvatar(
                              radius: 7,
                              backgroundColor: h.color,
                            ),
                            label: Text(
                              h.label,
                              style: theme.textTheme.labelMedium,
                            ),
                            selectedColor: h.color.withValues(alpha: 0.22),
                            side: BorderSide(
                              color: controller.activeFieldKey == h.fieldKey
                                  ? h.color
                                  : scheme.outlineVariant,
                            ),
                            onSelected: (_) => _onHighlighterTapped(h),
                          ),
                          const SizedBox(width: 6),
                        ],
                        ActionChip(
                          key: const ValueKey('highlighter_eraser'),
                          avatar: const Icon(Icons.format_clear, size: 16),
                          label: const Text('Quitar'),
                          onPressed: _clearSelectionHighlight,
                        ),
                        const SizedBox(width: 6),
                        ActionChip(
                          key: const ValueKey('highlighter_add_custom'),
                          avatar: const Icon(Icons.add, size: 16),
                          label: const Text('Nuevo'),
                          onPressed: _openCreateHighlighterDialog,
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // --- Contextual bar cuando el cursor está sobre CIE-10 azul o un campo ---
              if (currentCie != null || currentSpan != null || (dlc?.isSupported == true && !dlc!.isProActive))
                TextFieldTapRegion(
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: 4,
                    ),
                    color: scheme.surfaceContainerLowest,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (currentCie != null)
                          ActionChip(
                            key: const ValueKey('smart_notepad_cie10_tap_chip'),
                            backgroundColor: const Color(0xFFE3F2FD),
                            avatar: const Icon(
                              Icons.medical_information_outlined,
                              size: 16,
                              color: Color(0xFF1565C0),
                            ),
                            label: Text(
                              'CIE-10 "${currentCie.rawTerm}" → ${currentCie.suggestions.first.code}',
                              style: const TextStyle(color: Color(0xFF1565C0)),
                            ),
                            onPressed: () => _showCie10ReplaceSheet(currentCie),
                          ),
                        if (currentSpan != null) ...[
                          Text(
                            'Campo: ${controller.highlighterFor(currentSpan.fieldKey)?.label ?? currentSpan.fieldKey}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: controller
                                      .highlighterFor(currentSpan.fieldKey)
                                      ?.color ??
                                  scheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          ActionChip(
                            avatar: const Icon(Icons.unfold_more, size: 14),
                            label: const Text('+ Línea'),
                            visualDensity: VisualDensity.compact,
                            onPressed: () =>
                                controller.expandSpanToNextLine(currentSpan),
                          ),
                          ActionChip(
                            avatar: const Icon(Icons.close, size: 14),
                            label: const Text('Quitar'),
                            visualDensity: VisualDensity.compact,
                            onPressed: () =>
                                controller.reassignSpan(currentSpan, null),
                          ),
                        ],
                        if (dlc != null && dlc.isSupported && !dlc.isProActive)
                          InkWell(
                            onTap: () async {
                              final ragEngine = RagEngineScope.maybeOf(context);
                              await Navigator.of(context)
                                  .pushNamed(AppRoutes.aiProDlc);
                              if (mounted) {
                                await _runAnalyze(
                                  ragEngine: ragEngine,
                                  quiet: true,
                                );
                              }
                            },
                            child: Text(
                              'Modo Lite · Activar IA Pro',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.primary,
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),

              // --- Hoja en blanco continua (Título en línea completa + Bloc de notas) ---
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    AppSpacing.sm,
                    AppSpacing.md,
                    AppSpacing.md,
                  ),
                  child: Container(
                    width: double.infinity,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: theme.brightness == Brightness.dark
                          ? scheme.surface
                          : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: scheme.outlineVariant),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          color: scheme.surfaceContainerLow
                              .withValues(alpha: 0.45),
                          child: TextField(
                            key: const ValueKey('smart_notepad_title_field'),
                            controller: _titleController,
                            maxLines: 1,
                            textCapitalization: TextCapitalization.sentences,
                            textInputAction: TextInputAction.next,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                            decoration: InputDecoration(
                              hintText: 'Nombre de la nota...',
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                              isDense: true,
                              suffixIcon: Icon(
                                Icons.edit_outlined,
                                size: 17,
                                color: scheme.onSurfaceVariant,
                              ),
                              contentPadding: const EdgeInsets.fromLTRB(
                                16,
                                12,
                                12,
                                12,
                              ),
                            ),
                          ),
                        ),
                        Divider(
                          height: 1,
                          thickness: 1,
                          color: scheme.outlineVariant,
                        ),
                        Expanded(
                          child: ClipRect(
                            child: TextField(
                              key: const ValueKey('smart_notepad_editor'),
                              controller: controller,
                              focusNode: _editorFocus,
                              maxLines: null,
                              expands: true,
                              textAlignVertical: TextAlignVertical.top,
                              onChanged: _onTextTyped,
                              onTap: _handleEditorTap,
                              style: theme.textTheme.bodyLarge?.copyWith(
                                height: 1.55,
                              ),
                              decoration: const InputDecoration(
                                hintText:
                                    'Escribe aquí la nota clínica libremente con '
                                    'tu teclado, o toca "Importar" para cargar '
                                    'fotos o documentos (PDF/DOCX)...\n\n'
                                    'Selecciona cualquier frase y toca un '
                                    'resaltador arriba para asignarla o corregirla.',
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                filled: false,
                                contentPadding: EdgeInsets.fromLTRB(
                                  16,
                                  14,
                                  16,
                                  84,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),

          // --- Botón unificado para importar fotos (OCR) o documentos (PDF/DOCX) ---
          Positioned(
            right: 24,
            bottom: 24,
            child: SafeArea(
              child: FloatingActionButton.extended(
                key: const ValueKey('smart_notepad_import_fab'),
                heroTag: 'notepad_import_fab',
                tooltip: 'Importar desde fotos o documentos',
                onPressed: _showImportOptionsSheet,
                icon: const Icon(Icons.upload_outlined),
                label: const Text('Importar'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CreateHighlighterDialog extends StatefulWidget {
  const _CreateHighlighterDialog({
    required this.availableColors,
    this.initialAnchor = '',
  });

  final List<Color> availableColors;
  final String initialAnchor;

  @override
  State<_CreateHighlighterDialog> createState() =>
      _CreateHighlighterDialogState();
}

class _CreateHighlighterDialogState extends State<_CreateHighlighterDialog> {
  final _labelController = TextEditingController();
  late final TextEditingController _anchorsController;
  late Color _selectedColor;

  @override
  void initState() {
    super.initState();
    _selectedColor = widget.availableColors.first;
    _anchorsController = TextEditingController(text: widget.initialAnchor);
  }

  @override
  void dispose() {
    _labelController.dispose();
    _anchorsController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Nuevo resaltador'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('custom_highlighter_label'),
              controller: _labelController,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Etiqueta del campo',
                hintText: 'Ej.: Signos de alarma',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('custom_highlighter_anchors'),
              controller: _anchorsController,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Frases ancla (una por línea)',
                hintText: 'Ej.: Acudir si presenta fiebre persistente o disnea',
              ),
            ),
            const SizedBox(height: 12),
            const Text('Color disponible'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final c in widget.availableColors)
                  GestureDetector(
                    onTap: () => setState(() => _selectedColor = c),
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _selectedColor == c
                              ? Colors.black
                              : Colors.transparent,
                          width: 2.5,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          key: const ValueKey('custom_highlighter_save'),
          onPressed: () {
            final label = _labelController.text.trim();
            if (label.isEmpty) return;
            final anchors = _anchorsController.text
                .split('\n')
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty)
                .toList(growable: false);
            Navigator.of(context).pop(
              (label: label, color: _selectedColor, anchors: anchors),
            );
          },
          child: const Text('Crear'),
        ),
      ],
    );
  }
}
