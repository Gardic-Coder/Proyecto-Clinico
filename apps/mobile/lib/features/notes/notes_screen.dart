import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../ai/field_mapping.dart';
import '../../app/router/app_routes.dart';
import '../../app/state/app_scope.dart';
import '../../config.dart';
import '../../design_system/design_system.dart';
import '../../patients/state/active_patient_controller.dart';
import '../../platform/storage/clinical_storage.dart';
import '../../storage/uuid_v7.dart';
import '../../templates/models/note_models.dart';
import '../../templates/models/template_models.dart';
import '../capture/capture_mode.dart';
import '../capture/capture_to_template_flow.dart';
import '../capture/page_train/page_train_models.dart';
import '../import/document_import_sheet.dart';
import '../import/document_importer_factory.dart';
import '../patients/patient_selector.dart';
import 'note_draft_conflict_dialog.dart';
import 'note_field_widgets.dart';

/// Vista principal de Notas clínicas locales cifradas: listado, búsqueda FTS5,
/// filtros, ordenación y acceso a creación/detalle (#16).
///
/// El acceso a funciones de IA (llenar plantilla desde foto o desde audio)
/// permanece oculto por defecto mientras [enableAiCapture] sea `false`.
class NotesScreen extends StatefulWidget {
  const NotesScreen({
    super.key,
    this.enableAiCapture = AppConfig.enableAiCapture,
    this.onCapturePhotos,
  });

  final bool enableAiCapture;
  final Future<PageTrainResult?> Function(BuildContext context)?
      onCapturePhotos;

  @override
  State<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends State<NotesScreen> {
  static const String _defaultTemplatePrefKey =
      'mednexo.notes.default_template_id';

  final _searchController = TextEditingController();
  Timer? _searchDebounce;

  ClinicalStorage? _attachedStorage;
  ActivePatientController? _activePatient;
  String? _activePatientId;
  bool _loading = false;
  String? _error;
  List<Note> _notes = const [];
  NoteAutosaveDraft? _pendingDraft;
  NoteStatus? _statusFilter;
  NoteSortOrder _sortOrder = NoteSortOrder.updatedDesc;
  String? _defaultTemplateId;

  @override
  void initState() {
    super.initState();
    _loadDefaultTemplatePref();
  }

  Future<void> _loadDefaultTemplatePref() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_defaultTemplatePrefKey);
      if (mounted && saved != null && saved.isNotEmpty) {
        setState(() => _defaultTemplateId = saved);
      }
    } catch (_) {
      // Silencioso: sin preferencia guardada simplemente muestra la lista normal.
    }
  }

  Future<void> _setDefaultTemplatePref(String? templateId) async {
    setState(() => _defaultTemplateId = templateId);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (templateId == null || templateId.isEmpty) {
        await prefs.remove(_defaultTemplatePrefKey);
      } else {
        await prefs.setString(_defaultTemplatePrefKey, templateId);
      }
    } catch (_) {
      // Silencioso si SharedPreferences no está disponible.
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final storage = StorageScope.maybeOf(context);
    if (_attachedStorage != storage) {
      _attachedStorage?.removeListener(_onStorageChanged);
      _attachedStorage = storage;
      _attachedStorage?.addListener(_onStorageChanged);
      _reloadNotes();
    }
    final activePatient = ActivePatientScope.maybeOf(context);
    if (_activePatient != activePatient) {
      _activePatient?.removeListener(_onActivePatientChanged);
      _activePatient = activePatient;
      _activePatient?.addListener(_onActivePatientChanged);
      _activePatientId = activePatient?.patientId;
      _reloadNotes();
    }
  }

  void _onActivePatientChanged() {
    if (!mounted) return;
    setState(() => _activePatientId = _activePatient?.patientId);
    _reloadNotes();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _attachedStorage?.removeListener(_onStorageChanged);
    _activePatient?.removeListener(_onActivePatientChanged);
    super.dispose();
  }

  void _onStorageChanged() {
    if (!mounted) return;
    _reloadNotes();
  }

  Future<void> _reloadNotes() async {
    final storage = _attachedStorage;
    final repo = storage?.noteRepository;
    if (storage == null || !storage.isReady || repo == null) {
      if (mounted) {
        setState(() {
          _notes = const [];
          _pendingDraft = null;
          _loading = false;
          _error = null;
        });
      }
      return;
    }

    setState(() {
      _loading = _notes.isEmpty;
      _error = null;
    });

    try {
      final rawQuery = _searchController.text.trim();
      List<Note> results;
      if (rawQuery.isNotEmpty) {
        results = await repo.searchNotes(rawQuery);
        if (_activePatientId != null) {
          results = results
              .where((n) => n.patientId == _activePatientId)
              .toList(growable: false);
        }
        if (_statusFilter != null) {
          results = results
              .where((n) => n.status == _statusFilter)
              .toList(growable: false);
        }
      } else {
        results = await repo.listNotes(
          patientId: _activePatientId,
          status: _statusFilter,
          sortOrder: _sortOrder,
        );
      }
      final pendingDraft = await storage.noteDraftStore?.loadDraft();
      if (!mounted) return;
      setState(() {
        _notes = results;
        _pendingDraft = pendingDraft;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudieron cargar las notas locales: $e';
        _loading = false;
      });
    }
  }

  void _onSearchChanged(String _) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 180), _reloadNotes);
    setState(() {});
  }

  Future<void> _resumePendingDraft() async {
    await Navigator.of(context).pushNamed<String>(
      AppRoutes.noteEditor,
      arguments: const NoteEditorRouteArgs(resumeAutosaveDraft: true),
    );
    if (mounted) {
      await _reloadNotes();
    }
  }

  Future<void> _discardPendingDraft() async {
    await _attachedStorage?.noteDraftStore?.clearDraft();
    if (mounted) {
      await _reloadNotes();
    }
  }

  Future<void> _openNotebook({String? noteId}) async {
    final registry = _attachedStorage?.templateRegistry;
    var templateId = _defaultTemplateId;
    if (templateId == null || templateId.isEmpty) {
      final all = registry?.all() ?? const <Template>[];
      if (all.isEmpty) {
        _showSnack('No hay plantillas disponibles para la libreta.');
        return;
      }
      templateId = all.first.id;
    }
    await Navigator.of(context).pushNamed<bool>(
      AppRoutes.smartNotepad,
      arguments: SmartNotepadRouteArgs(
        noteId: noteId,
        templateId: templateId,
        patientId: _activePatientId,
      ),
    );
    if (mounted) await _reloadNotes();
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _capturePhotosToNote() async {
    final registry = _attachedStorage?.templateRegistry;
    final available = registry?.all() ?? const <Template>[];
    if (available.isEmpty) {
      _showSnack('No hay plantillas disponibles para llenar.');
      return;
    }

    String? chosenTemplateId;
    if (available.length == 1) {
      chosenTemplateId = available.single.id;
    } else {
      chosenTemplateId = await _pickTemplate(
        available,
        title: 'Elige la plantilla a llenar desde fotos',
      );
    }
    if (chosenTemplateId == null || !mounted) return;

    final template = registry?.byId(chosenTemplateId)?.activeVersion;
    if (template == null) return;

    final trainResult = widget.onCapturePhotos != null
        ? await widget.onCapturePhotos!(context)
        : await Navigator.of(context).pushNamed<PageTrainResult>(
            AppRoutes.pageTrain,
          );
    if (trainResult == null || !mounted) return;

    final ragEngine = RagEngineScope.maybeOf(context);
    final coordinator = CaptureToTemplateCoordinator(
      fieldMapBackend: ragEngine?.activeFieldMapBackend() ??
          const HeuristicFieldMapBackend(),
    );
    final ingestion = await coordinator.runFromPageTrainResult(
      result: trainResult,
      template: template,
      noteId: UuidV7.generate(),
      patient: _activePatient?.patient,
    );
    if (!mounted) return;
    if (!ingestion.isDone || ingestion.fragments.isEmpty) {
      _showSnack(
        ingestion.errorMessage ??
            'No se pudo extraer texto de las fotos capturadas.',
      );
      return;
    }

    final dateLabel = DateTime.now().toIso8601String().split('T').first;
    await Navigator.of(context).pushNamed<bool>(
      AppRoutes.notebook,
      arguments: NotebookRouteArgs(
        templateId: chosenTemplateId,
        patientId: _activePatientId,
        initialTitle: '${template.title} (OCR) — $dateLabel',
        initialFragments: ingestion.fragments,
        initialFieldMap: ingestion.fieldMap,
        initialPiiMapping: ingestion.egress?.mapping,
        initialUsedServer: ingestion.telemetry.usedServer,
      ),
    );
    if (mounted) await _reloadNotes();
  }

  Future<void> _importDocument() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf', 'docx', 'doc'],
    );
    if (picked.isEmpty) return;
    final file = picked.first;
    final bytes = await file.readAsBytes();

    if (!mounted) return;
    final importer = createDocumentImporter();
    try {
      final document = await showDocumentImportSheet(
        context,
        fileName: file.name,
        bytes: bytes,
        importer: importer,
      );
      if (document == null || !mounted) return;

      final title = document.fileName.length > 80
          ? 'Importado: ${document.fileName.substring(0, 77)}…'
          : 'Importado: ${document.fileName}';

      final registry = _attachedStorage?.templateRegistry;
      final available = registry?.all() ?? const <Template>[];
      var resolvedTemplateId = _detectImportTemplateId(
        available,
        document.text,
      );
      if (resolvedTemplateId == null && available.length > 1) {
        resolvedTemplateId = await _pickTemplate(
          available,
          title: 'Elige la plantilla para este documento',
        );
        if (resolvedTemplateId == null || !mounted) return;
      }
      resolvedTemplateId ??= _defaultTemplateId ??
          (available.isNotEmpty ? available.first.id : null);

      await Navigator.of(context).pushNamed<bool>(
        AppRoutes.smartNotepad,
        arguments: SmartNotepadRouteArgs(
          templateId: resolvedTemplateId,
          patientId: _activePatientId,
          initialTitle: title,
          initialText: document.text,
        ),
      );
      if (mounted) await _reloadNotes();
    } finally {
      await importer.dispose();
    }
  }

  Future<void> _createNote() async {
    final storage = _attachedStorage;
    if (storage != null) {
      final resolution = await resolvePendingDraftConflict(
        context,
        storage: storage,
      );
      if (!mounted || resolution == PendingDraftResolution.cancelled) return;
      if (resolution == PendingDraftResolution.resumePending) {
        await _resumePendingDraft();
        return;
      }
      await _reloadNotes();
      if (!mounted) return;
    }

    final registry = _attachedStorage?.templateRegistry;
    final available = registry?.all() ?? const <Template>[];
    if (available.isEmpty) return;

    final chosenTemplateId = await _pickTemplate(available);
    if (chosenTemplateId == null || !mounted) return;
    await Navigator.of(context).pushNamed<bool>(
      AppRoutes.smartNotepad,
      arguments: SmartNotepadRouteArgs(
        templateId: chosenTemplateId,
        patientId: _activePatientId,
      ),
    );
    if (mounted) {
      await _reloadNotes();
    }
  }

  static String? _detectImportTemplateId(
    List<Template> available,
    String text,
  ) {
    if (available.isEmpty) return null;
    final upper = text.toUpperCase();
    final isIngreso = upper.contains('RESUMEN DE INGRESO') ||
        upper.contains('EXAMEN FUNCIONAL') ||
        (upper.contains('ANTECEDENTES PERSONALES') &&
            upper.contains('PLAN DE TRABAJO')) ||
        (upper.contains('SE TRATA DE PACIENTE') &&
            upper.contains('EXAMEN F'));
    if (isIngreso) {
      for (final tpl in available) {
        final slug = (tpl.slug ?? '').toLowerCase();
        final title = (tpl.activeVersion?.title ?? '').toLowerCase();
        if (slug == 'ingreso' || title.contains('ingreso')) {
          return tpl.id;
        }
      }
    }
    if (upper.contains('NOTA DE EVOLUCI') ||
        (upper.contains('SUBJETIVO') && upper.contains('OBJETIVO'))) {
      for (final tpl in available) {
        final slug = (tpl.slug ?? '').toLowerCase();
        final title = (tpl.activeVersion?.title ?? '').toLowerCase();
        if (slug == 'evolucion' ||
            slug == 'soap' ||
            title.contains('evoluci') ||
            title.contains('soap')) {
          return tpl.id;
        }
      }
    }
    return null;
  }

  Future<String?> _pickTemplate(
    List<Template> available, {
    String title = 'Elige una plantilla',
  }) async {
    // Ordenamos dejando primero la plantilla predeterminada (si existe).
    final ordered = [...available]..sort((a, b) {
        if (a.id == _defaultTemplateId) return -1;
        if (b.id == _defaultTemplateId) return 1;
        final titleA = a.activeVersion?.title ?? a.id;
        final titleB = b.activeVersion?.title ?? b.id;
        return titleA.compareTo(titleB);
      });

    return showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            final theme = Theme.of(sheetContext);
            final scheme = theme.colorScheme;
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.md,
                        0,
                        AppSpacing.md,
                        AppSpacing.xs,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Selecciona el formato clínico para tu nueva nota '
                            'o marca una como predeterminada.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    for (final tpl in ordered)
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.md,
                          vertical: AppSpacing.xxs,
                        ),
                        leading: AppIconBadge(
                          icon: tpl.id == _defaultTemplateId
                              ? Icons.verified_outlined
                              : Icons.view_list_outlined,
                          size: 38,
                          iconSize: 19,
                        ),
                        title: Row(
                          children: [
                            Flexible(
                              child: Text(
                                tpl.activeVersion?.title ?? tpl.id,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (tpl.id == _defaultTemplateId) ...[
                              const SizedBox(width: AppSpacing.xs),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.xs,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.primaryContainer,
                                  borderRadius: AppRadius.pillAll,
                                ),
                                child: Text(
                                  'Predeterminada',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: scheme.onPrimaryContainer,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        subtitle: tpl.activeVersion?.description != null
                            ? Text(
                                tpl.activeVersion!.description!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              )
                            : null,
                        trailing: IconButton(
                          tooltip: tpl.id == _defaultTemplateId
                              ? 'Quitar como predeterminada'
                              : 'Marcar como predeterminada',
                          icon: Icon(
                            tpl.id == _defaultTemplateId
                                ? Icons.star
                                : Icons.star_border,
                            color: tpl.id == _defaultTemplateId
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                          onPressed: () async {
                            final next =
                                tpl.id == _defaultTemplateId ? null : tpl.id;
                            await _setDefaultTemplatePref(next);
                            setSheetState(() {});
                          },
                        ),
                        onTap: () => Navigator.of(sheetContext).pop(tpl.id),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _openDetail(Note note) async {
    await Navigator.of(context).pushNamed<bool>(
      AppRoutes.smartNotepad,
      arguments: SmartNotepadRouteArgs(noteId: note.id),
    );
    if (!mounted) return;
    final repo = _attachedStorage?.noteRepository;
    final stillThere = repo == null ? note : await repo.getNoteById(note.id);
    await _reloadNotes();
    if (stillThere == null && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: const Text('Nota eliminada.'),
            action: SnackBarAction(
              label: 'Deshacer',
              onPressed: () async {
                final r = _attachedStorage?.noteRepository;
                if (r == null) return;
                await r.restoreNote(note.id);
                await _reloadNotes();
              },
            ),
          ),
        );
    }
  }

  Future<void> _selectPatient() async {
    final repository = _attachedStorage?.patientRepository;
    if (repository == null) return;
    final selected = await PatientSelectorSheet.show(
      context,
      repository: repository,
      selectedPatientId: _activePatientId,
    );
    if (selected != null && mounted) {
      _activePatient?.select(selected);
    }
  }

  Future<void> _openPatientTimeline() async {
    final patientId = _activePatientId;
    if (patientId == null) return;
    await Navigator.of(context).pushNamed<void>(
      AppRoutes.patientTimeline,
      arguments: PatientTimelineRouteArgs(patientId: patientId),
    );
    if (mounted) await _reloadNotes();
  }

  void _clearActivePatient() {
    _activePatient?.clear();
  }

  Future<void> _showAiOptions(BuildContext context) async {
    final selected = await showModalBottomSheet<CaptureMode>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const Icon(Icons.document_scanner_outlined),
                  title: const Text('Llenar plantilla desde foto'),
                  onTap: () => Navigator.of(sheetContext).pop(CaptureMode.image),
                ),
                ListTile(
                  leading: const Icon(Icons.mic_outlined),
                  title: const Text('Llenar plantilla desde audio'),
                  onTap: () => Navigator.of(sheetContext).pop(CaptureMode.audio),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (selected == null || !context.mounted) return;
    await Navigator.of(context).pushNamed(
      AppRoutes.capture,
      arguments: CaptureRouteArgs(initialMode: selected),
    );
  }

  String _templateTitle(String templateId) {
    final Template? tpl = _attachedStorage?.templateRegistry?.byId(templateId);
    return tpl?.activeVersion?.title ?? templateId;
  }

  String _sortLabel(NoteSortOrder order) {
    return switch (order) {
      NoteSortOrder.updatedDesc => 'Más recientes',
      NoteSortOrder.updatedAsc => 'Más antiguas',
      NoteSortOrder.createdDesc => 'Fecha de creación',
      NoteSortOrder.titleAsc => 'Título A–Z',
    };
  }

  @override
  Widget build(BuildContext context) {
    final storageReady = _attachedStorage?.isReady == true;
    final hasActiveFilters =
        _searchController.text.trim().isNotEmpty || _statusFilter != null;

    if (!storageReady) {
      return AppEmptyState(
        icon: Icons.description_outlined,
        badgeText: 'Cifrado en este dispositivo',
        title: 'Notas clínicas locales',
        description: 'Tus notas viven cifradas en este dispositivo y están '
            'disponibles incluso sin conexión.',
        actionLabel: widget.enableAiCapture ? 'Funciones de IA' : null,
        actionIcon: widget.enableAiCapture ? Icons.auto_awesome_outlined : null,
        onAction: widget.enableAiCapture ? () => _showAiOptions(context) : null,
      );
    }

    final showEmptyCta =
        !_loading && _error == null && _notes.isEmpty && !hasActiveFilters;

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final semantic = MedNexoSemanticColors.of(context);
    final activePatient = _activePatient?.patient;

    return Scaffold(
      floatingActionButton: showEmptyCta
          ? null
          : FloatingActionButton.extended(
              key: const ValueKey('new_note_fab'),
              heroTag: 'notes_fab',
              onPressed: _createNote,
              icon: const Icon(Icons.add),
              label: const Text('Nueva nota'),
            ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: AppSpacing.contentMaxWidth,
          ),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.md,
                  AppSpacing.sm,
                  AppSpacing.md,
                  AppSpacing.xs,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          height: 46,
                          width: 46,
                          decoration: BoxDecoration(
                            color: activePatient != null
                                ? scheme.primaryContainer
                                : scheme.surface,
                            borderRadius: const BorderRadius.all(
                              Radius.circular(12),
                            ),
                            border: Border.all(
                              color: activePatient != null
                                  ? scheme.primary.withValues(alpha: 0.3)
                                  : semantic.borderSubtle,
                            ),
                          ),
                          child: IconButton(
                            key: const ValueKey('active_patient_selector'),
                            padding: EdgeInsets.zero,
                            tooltip: activePatient?.displayName ??
                                'Seleccionar paciente',
                            onPressed: _selectPatient,
                            icon: activePatient == null
                                ? Icon(
                                    Icons.person_search_outlined,
                                    color: scheme.onSurfaceVariant,
                                  )
                                : CircleAvatar(
                                    radius: 15,
                                    backgroundColor: scheme.primary,
                                    foregroundColor: scheme.onPrimary,
                                    child: Text(
                                      activePatient.displayName.trim().isEmpty
                                          ? '?'
                                          : activePatient.displayName
                                              .trim()[0]
                                              .toUpperCase(),
                                      style:
                                          theme.textTheme.labelMedium?.copyWith(
                                        color: scheme.onPrimary,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(
                          child: TextField(
                            key: const ValueKey('notes_search_field'),
                            controller: _searchController,
                            onChanged: _onSearchChanged,
                            textInputAction: TextInputAction.search,
                            decoration: InputDecoration(
                              hintText: 'Buscar en notas clínicas...',
                              prefixIcon: const Icon(Icons.search),
                              suffixIcon: _searchController.text.isNotEmpty
                                  ? IconButton(
                                      tooltip: 'Limpiar búsqueda',
                                      icon: const Icon(Icons.close, size: 18),
                                      onPressed: () {
                                        _searchController.clear();
                                        _reloadNotes();
                                      },
                                    )
                                  : null,
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        PopupMenuButton<NoteSortOrder>(
                          key: const ValueKey('notes_sort_button'),
                          tooltip: 'Ordenar: ${_sortLabel(_sortOrder)}',
                          initialValue: _sortOrder,
                          onSelected: (next) {
                            setState(() => _sortOrder = next);
                            _reloadNotes();
                          },
                          itemBuilder: (_) => [
                            for (final order in NoteSortOrder.values)
                              PopupMenuItem<NoteSortOrder>(
                                value: order,
                                child: Row(
                                  children: [
                                    Expanded(child: Text(_sortLabel(order))),
                                    if (order == _sortOrder)
                                      Icon(
                                        Icons.check,
                                        size: 18,
                                        color: scheme.primary,
                                      ),
                                  ],
                                ),
                              ),
                          ],
                          child: Container(
                            height: 46,
                            width: 46,
                            decoration: BoxDecoration(
                              color: scheme.surface,
                              borderRadius: const BorderRadius.all(
                                Radius.circular(12),
                              ),
                              border: Border.all(color: semantic.borderSubtle),
                            ),
                            child: Icon(
                              Icons.sort,
                              size: 20,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs + 2),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          if (DlcScope.maybeOf(context) case final dlc?
                              when dlc.isSupported) ...[
                            ActionChip(
                              key: const ValueKey('notes_ai_mode_chip'),
                              avatar: Icon(
                                dlc.isProActive
                                    ? Icons.auto_awesome
                                    : Icons.download_for_offline_outlined,
                                size: 16,
                              ),
                              label: Text(
                                dlc.isBusy
                                    ? 'Descargando Pro ${(dlc.progress * 100).toStringAsFixed(0)}%'
                                    : dlc.isProActive
                                        ? 'IA Pro local'
                                        : 'Modo Lite · Activar Pro',
                              ),
                              onPressed: () => Navigator.of(context)
                                  .pushNamed(AppRoutes.aiProDlc),
                            ),
                            const SizedBox(width: AppSpacing.xs),
                          ],
                          if (activePatient != null) ...[
                            ActionChip(
                              key: const ValueKey('open_patient_timeline'),
                              avatar: Icon(
                                Icons.history,
                                size: 16,
                                color: scheme.primary,
                              ),
                              label: Text(
                                activePatient.displayName,
                                overflow: TextOverflow.ellipsis,
                              ),
                              tooltip: 'Ver historia del paciente activo',
                              onPressed: _openPatientTimeline,
                            ),
                            IconButton(
                              key: const ValueKey('clear_active_patient'),
                              tooltip: 'Quitar paciente activo',
                              onPressed: _clearActivePatient,
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(Icons.close, size: 16),
                            ),
                            const SizedBox(width: AppSpacing.xs),
                          ],
                          ChoiceChip(
                            label: const Text('Todas'),
                            selected: _statusFilter == null,
                            onSelected: (_) {
                              setState(() => _statusFilter = null);
                              _reloadNotes();
                            },
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          ChoiceChip(
                            label: const Text('Borrador'),
                            selected: _statusFilter == NoteStatus.draft,
                            onSelected: (_) {
                              setState(
                                () => _statusFilter = NoteStatus.draft,
                              );
                              _reloadNotes();
                            },
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          ChoiceChip(
                            label: const Text('Finalizada'),
                            selected: _statusFilter == NoteStatus.finalized,
                            onSelected: (_) {
                              setState(
                                () => _statusFilter = NoteStatus.finalized,
                              );
                              _reloadNotes();
                            },
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Container(
                            width: 1,
                            height: 22,
                            color: semantic.borderSubtle,
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Tooltip(
                            message: 'Llenar plantilla desde fotos (OCR)',
                            child: ActionChip(
                              key: const ValueKey(
                                'capture_photos_to_note_button',
                              ),
                              avatar: Icon(
                                Icons.document_scanner_outlined,
                                size: 16,
                                color: scheme.primary,
                              ),
                              label: const Text('Escanear'),
                              onPressed: _capturePhotosToNote,
                            ),
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          Tooltip(
                            message: 'Libreta inteligente',
                            child: ActionChip(
                              key: const ValueKey('notebook_button'),
                              avatar: Icon(
                                Icons.auto_stories_outlined,
                                size: 16,
                                color: scheme.primary,
                              ),
                              label: const Text('Libreta'),
                              onPressed: () => _openNotebook(),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          Tooltip(
                            message: 'Importar documento (.docx/.pdf)',
                            child: ActionChip(
                              key: const ValueKey('import_document_button'),
                              avatar: Icon(
                                Icons.upload_file_outlined,
                                size: 16,
                                color: scheme.primary,
                              ),
                              label: const Text('Importar'),
                              onPressed: _importDocument,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (_pendingDraft != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    0,
                    AppSpacing.md,
                    AppSpacing.xs,
                  ),
                  child: AppInlineBanner(
                    key: const ValueKey('pending_draft_recovery_banner'),
                    tone: AppBannerTone.info,
                    title: 'Edición pendiente recuperada',
                    message:
                        '${_pendingDraft!.title.trim().isEmpty ? 'Nota sin título' : _pendingDraft!.title.trim()} · ${formatClinicalTimestamp(_pendingDraft!.updatedAt)}',
                    action: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton(
                          key: const ValueKey('resume_pending_draft_button'),
                          onPressed: _resumePendingDraft,
                          child: const Text('Continuar'),
                        ),
                        IconButton(
                          key: const ValueKey('discard_pending_draft_button'),
                          tooltip: 'Descartar copia temporal',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: _discardPendingDraft,
                        ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: _buildListBody(
                  context,
                  hasActiveFilters: hasActiveFilters,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildListBody(
    BuildContext context, {
    required bool hasActiveFilters,
  }) {
    if (_loading) {
      return const AppLoadingState(
        useSkeleton: true,
        skeletonItemCount: 3,
      );
    }

    if (_error != null) {
      return AppErrorState(
        title: 'No se pudieron cargar las notas',
        message: _error!,
        onRetry: _reloadNotes,
      );
    }

    if (_notes.isEmpty) {
      if (hasActiveFilters) {
        return AppEmptyState(
          icon: Icons.search_off_outlined,
          title: 'Sin coincidencias',
          description:
              'No encontramos notas que coincidan con tu búsqueda o filtro actual.',
          actionLabel: 'Limpiar filtros',
          onAction: () {
            _searchController.clear();
            setState(() => _statusFilter = null);
            _reloadNotes();
          },
        );
      }

      return AppEmptyState(
        icon: Icons.description_outlined,
        badgeText: 'Cifrado en este dispositivo',
        title: 'Notas clínicas locales',
        description: 'Tus notas viven cifradas en este dispositivo y están '
            'disponibles incluso sin conexión.',
        actionLabel: widget.enableAiCapture ? 'Funciones de IA' : 'Nueva nota',
        actionIcon: widget.enableAiCapture
            ? Icons.auto_awesome_outlined
            : Icons.add,
        onAction: widget.enableAiCapture
            ? () => _showAiOptions(context)
            : _createNote,
      );
    }

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final semantic = MedNexoSemanticColors.of(context);
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.xs,
        AppSpacing.md,
        88,
      ),
      itemCount: _notes.length,
      separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
      itemBuilder: (context, index) {
        final note = _notes[index];
        final excerpt = buildNoteExcerpt(note);
        final isFinalized = note.status == NoteStatus.finalized;
        return AppSectionCard(
          padding: const EdgeInsets.all(AppSpacing.md),
          accentColor: isFinalized
              ? semantic.success
              : scheme.primary.withValues(alpha: 0.45),
          onTap: () => _openDetail(note),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      note.title,
                      style: theme.textTheme.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  NoteStatusBadge(status: note.status),
                ],
              ),
              if (excerpt.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  excerpt,
                  style: theme.textTheme.bodySmall?.copyWith(height: 1.45),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.xs,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: semantic.surfaceSubtle,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.article_outlined,
                            size: 13,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              _templateTitle(note.templateId),
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Icon(
                    Icons.schedule,
                    size: 13,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    formatClinicalTimestamp(note.updatedAt),
                    style: AppTypography.tabular(
                      theme.textTheme.labelSmall!,
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
