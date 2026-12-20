import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/router/app_routes.dart';
import '../../app/state/app_scope.dart';
import '../../design_system/design_system.dart';
import '../../patients/models/patient.dart';
import '../../platform/storage/clinical_storage.dart';
import '../../storage/uuid_v7.dart';
import '../../templates/models/field_definition.dart';
import '../../templates/models/field_type.dart';
import '../../templates/models/note_models.dart';
import '../../templates/models/template_models.dart';
import '../capture/capture_to_template_flow.dart';
import '../capture/page_train/page_train_models.dart';
import '../notebook/notebook_controller.dart';
import '../notebook/notebook_preview_screen.dart';
import 'note_editor_validator.dart';
import 'note_field_widgets.dart';

/// Estado visual del autoguardado en la copia temporal cifrada.
enum _AutosaveState { idle, dirty, saving, saved, error }

/// Pantalla de creación y edición de una nota clínica cifrada local (#16, #20).
///
/// Toda modificación se autoguarda cifrada en el slot temporal único
/// (`DriftNoteDraftStore`) sin sobrescribir la nota original hasta que el
/// usuario pulsa **Guardar** (commit atómico) o **Descartar** (reversión).
class NoteEditorScreen extends StatefulWidget {
  const NoteEditorScreen({
    super.key,
    this.noteId,
    this.templateId,
    this.patientId,
    this.resumeAutosaveDraft = false,
    this.autosaveDebounce = const Duration(milliseconds: 1500),
    this.initialText,
    this.initialTitle,
    this.initialTextSource,
    this.onCapturePhotos,
  });

  final String? noteId;
  final String? templateId;
  final String? patientId;
  final bool resumeAutosaveDraft;
  final Duration autosaveDebounce;

  /// Texto importado que se coloca en el primer campo multilínea/texto.
  final String? initialText;
  final String? initialTitle;
  final NoteValueSource? initialTextSource;
  final Future<PageTrainResult?> Function(BuildContext context)?
      onCapturePhotos;

  bool get isEditing => noteId != null && noteId!.isNotEmpty;

  @override
  State<NoteEditorScreen> createState() => _NoteEditorScreenState();
}

class _NoteEditorScreenState extends State<NoteEditorScreen>
    with WidgetsBindingObserver {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final Map<String, TextEditingController> _fieldControllers = {};
  final Map<String, Object?> _fieldValues = {};
  final Map<String, NoteValueSource> _initialSources = {};

  Timer? _autosaveTimer;
  bool _loading = true;
  bool _saving = false;
  bool _initialized = false;
  bool _hasUncommittedChanges = false;
  bool _hasPendingAutosaveWrite = false;
  bool _autosaveInFlight = false;
  bool _resumedFromDraft = false;

  _AutosaveState _autosaveState = _AutosaveState.idle;
  DateTime? _lastAutosavedAt;
  String? _error;
  String? _validationSummary;

  Note? _existingNote;
  TemplateVersion? _templateVersion;
  NoteStatus _status = NoteStatus.draft;
  String _patientId = kPlaceholderPatientId;
  String? _encounterId;

  bool get _isEditingExisting => _existingNote != null || widget.isEditing;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  bool get _isEditingExisting => _existingNote != null || widget.isEditing;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      _loadInitialData();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      if (_hasPendingAutosaveWrite && !_saving) {
        _autosaveTimer?.cancel();
        unawaited(_performAutoSave());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autosaveTimer?.cancel();
    _titleController.dispose();
    for (final c in _fieldControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    setState(() {
      _loading = true;
      _error = null;
      _validationSummary = null;
    });

    final storage = StorageScope.maybeOf(context);
    final noteRepo = storage?.noteRepository;
    final draftStore = storage?.noteDraftStore;
    final templateRegistry = storage?.templateRegistry;

    if (noteRepo == null || templateRegistry == null) {
      setState(() {
        _error = 'El almacenamiento local cifrado no está disponible.';
        _loading = false;
      });
      return;
    }

    try {
      Note? existing;
      TemplateVersion? version;
      NoteAutosaveDraft? draftToRestore;

      if (widget.resumeAutosaveDraft && draftStore != null) {
        draftToRestore = await draftStore.loadDraft();
      } else if (widget.isEditing && draftStore != null) {
        final pending = await draftStore.loadDraft();
        if (pending != null && pending.sourceNoteId == widget.noteId) {
          draftToRestore = pending;
        }
      }

      if (draftToRestore != null) {
        if (draftToRestore.sourceNoteId != null &&
            draftToRestore.sourceNoteId!.isNotEmpty) {
          existing = await noteRepo.getNoteById(draftToRestore.sourceNoteId!);
        }
        version =
            await storage?.getTemplateVersion(
              draftToRestore.templateId,
              draftToRestore.templateVersion,
            ) ??
            templateRegistry.byId(draftToRestore.templateId)?.activeVersion;
      } else if (widget.isEditing) {
        existing = await noteRepo.getNoteById(widget.noteId!);
        if (existing == null) {
          if (!mounted) return;
          setState(() {
            _error = 'La nota solicitada no existe o fue eliminada.';
            _loading = false;
          });
          return;
        }
        version =
            await storage?.getTemplateVersion(
              existing.templateId,
              existing.templateVersion,
            ) ??
            templateRegistry.byId(existing.templateId)?.activeVersion;
      } else {
        Template? selectedTemplate;
        if (widget.templateId != null && widget.templateId!.isNotEmpty) {
          selectedTemplate = templateRegistry.byId(widget.templateId!);
        }
        final allTemplates = templateRegistry.all();
        selectedTemplate ??= allTemplates.isNotEmpty
            ? allTemplates.first
            : null;
        version = selectedTemplate?.activeVersion;
      }

      if (version == null) {
        if (!mounted) return;
        setState(() {
          _error = 'No se encontró una plantilla válida para esta nota.';
          _loading = false;
        });
        return;
      }

      _existingNote = existing;
      _templateVersion = version;
      _patientId =
          draftToRestore?.patientId ??
          existing?.patientId ??
          widget.patientId ??
          kPlaceholderPatientId;
      _encounterId = draftToRestore?.encounterId ?? existing?.encounterId;
      _resumedFromDraft = draftToRestore != null;
      _status = draftToRestore?.status ?? existing?.status ?? NoteStatus.draft;
      _titleController.text =
          draftToRestore?.title ??
          existing?.title ??
          '${version.title} — ${formatClinicalTimestamp(DateTime.now(), includeTime: false)}';

      _fieldValues.clear();
      for (final c in _fieldControllers.values) {
        c.dispose();
      }
      _fieldControllers.clear();

      for (final field in version.orderedFields) {
        final restoredVal = draftToRestore?.valueByKey(field.key)?.value;
        final existingVal = existing?.valueByKey(field.key)?.value;
        final initialVal = draftToRestore != null
            ? restoredVal
            : (existingVal ?? field.defaultValue);
        _fieldValues[field.key] = initialVal;

        if (field.type == FieldType.text ||
            field.type == FieldType.multiline ||
            field.type == FieldType.number) {
          _fieldControllers[field.key] = TextEditingController(
            text: initialVal == null ? '' : initialVal.toString(),
          );
        }
      }

      // Documento importado (.docx/.pdf): se coloca en el primer campo de texto
      // libre para que el médico lo revise y asigne al resto de la plantilla.
      final importedText = widget.initialText?.trim();
      if (draftToRestore == null && existing == null && importedText != null && importedText.isNotEmpty) {
        FieldDefinition? target;
        for (final field in version.orderedFields) {
          if (field.type == FieldType.multiline) {
            target = field;
            break;
          }
        }
        if (target == null) {
          for (final field in version.orderedFields) {
            if (field.type == FieldType.text) {
              target = field;
              break;
            }
          }
        }
        if (target == null) {
          if (!mounted) return;
          setState(() {
            _error = 'La plantilla no tiene un campo de texto libre donde '
                'colocar el documento importado.';
            _loading = false;
          });
          return;
        }
        _fieldValues[target.key] = importedText;
        _fieldControllers[target.key]?.text = importedText;
        _initialSources[target.key] =
            widget.initialTextSource ?? NoteValueSource.manual;
        if (widget.initialTitle?.trim().isNotEmpty == true) {
          _titleController.text = widget.initialTitle!.trim();
        }
      }

      if (draftToRestore != null) {
        _hasUncommittedChanges = true;
        _hasPendingAutosaveWrite = false;
        _autosaveState = _AutosaveState.saved;
        _lastAutosavedAt = draftToRestore.updatedAt;
      } else {
        _hasUncommittedChanges = false;
        _hasPendingAutosaveWrite = false;
        _autosaveState = _AutosaveState.idle;
        _lastAutosavedAt = null;
      }

      if (!mounted) return;
      setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo cargar el editor de nota: $e';
        _loading = false;
      });
    }
  }

  Map<String, String> _collectRawTexts() => {
    for (final entry in _fieldControllers.entries) entry.key: entry.value.text,
  };

  List<NoteFieldValue> _buildFieldValues(TemplateVersion version) {
    final values = <NoteFieldValue>[];
    for (final field in version.orderedFields) {
      final raw = _fieldValues[field.key];
      final isEmptyString = raw is String && raw.trim().isEmpty;
      final isEmptyList = raw is List && raw.isEmpty;
      if (raw == null || isEmptyString || isEmptyList) {
        continue;
      }
      final existingSource = _initialSources[field.key] ??
          _existingNote?.valueByKey(field.key)?.source ??
          NoteValueSource.manual;
      values.add(
        NoteFieldValue(
          fieldKey: field.key,
          fieldType: field.type,
          value: raw is String ? raw.trim() : raw,
          source: existingSource,
        ),
      );
    }
    return values;
  }

  void _markDirtyAndScheduleAutosave() {
    if (_loading || _saving) return;
    _hasUncommittedChanges = true;
    _hasPendingAutosaveWrite = true;
    _validationSummary = null;
    if (_autosaveState != _AutosaveState.dirty) {
      _autosaveState = _AutosaveState.dirty;
    }

    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(widget.autosaveDebounce, () {
      unawaited(_performAutoSave());
    });
  }

  Future<bool> _performAutoSave() async {
    if (_autosaveInFlight || _saving) return false;
    final storage = StorageScope.maybeOf(context);
    final draftStore = storage?.noteDraftStore;
    final version = _templateVersion;
    if (draftStore == null || version == null) return false;

    _autosaveInFlight = true;
    if (mounted) {
      setState(() => _autosaveState = _AutosaveState.saving);
    }

    try {
      final now = DateTime.now().toUtc();
      final draft = NoteAutosaveDraft(
        sourceNoteId: _existingNote?.id,
        patientId: _patientId,
        encounterId: _encounterId,
        templateId: version.templateId,
        templateVersion: version.version,
        contractVersion: kNoteContractVersion,
        title: _titleController.text.trim(),
        status: _status,
        values: _buildFieldValues(version),
        updatedAt: now,
      );
      await draftStore.saveDraft(draft);
      _hasPendingAutosaveWrite = false;
      _lastAutosavedAt = now;
      if (mounted) {
        setState(() => _autosaveState = _AutosaveState.saved);
      }
      return true;
    } catch (_) {
      if (mounted) {
        setState(() => _autosaveState = _AutosaveState.error);
      }
      return false;
    } finally {
      _autosaveInFlight = false;
    }
  }

  Future<void> _save() async {
    _autosaveTimer?.cancel();
    final version = _templateVersion;
    if (version == null) return;

    final formValid = _formKey.currentState?.validate() ?? false;
    final errors = NoteEditorValidator.validateAll(
      version,
      title: _titleController.text,
      values: _fieldValues,
      rawTexts: _collectRawTexts(),
      enforceRequired: _status == NoteStatus.finalized,
    );

    if (!formValid || errors.isNotEmpty) {
      final count = errors.length;
      setState(() {
        _validationSummary = count == 1
            ? 'Hay 1 campo por revisar antes de ${_status == NoteStatus.finalized ? 'finalizar' : 'guardar'} la nota.'
            : 'Hay $count campos por revisar antes de ${_status == NoteStatus.finalized ? 'finalizar' : 'guardar'} la nota.';
      });
      return;
    }

    final storage = StorageScope.maybeOf(context);
    final noteRepo = storage?.noteRepository;
    final draftStore = storage?.noteDraftStore;
    if (noteRepo == null) return;

    setState(() {
      _saving = true;
      _error = null;
      _validationSummary = null;
    });

    try {
      final now = DateTime.now().toUtc();
      final note = Note(
        id: _existingNote?.id ?? UuidV7.generate(),
        patientId: _patientId,
        encounterId: _encounterId,
        templateId: version.templateId,
        templateVersion: version.version,
        contractVersion: kNoteContractVersion,
        title: _titleController.text.trim(),
        status: _status,
        values: _buildFieldValues(version),
        createdAt: _existingNote?.createdAt ?? now,
        updatedAt: now,
      );

      if (draftStore != null) {
        await draftStore.commitNoteAndClearDraft(note, noteRepo);
      } else {
        await noteRepo.saveNote(note);
      }

      _hasUncommittedChanges = false;
      _hasPendingAutosaveWrite = false;
      if (!mounted) return;
      Navigator.of(context).pop<String>(note.id);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo guardar la nota: $e';
        _saving = false;
      });
    }
  }

  Future<void> _discardAndExit() async {
    _autosaveTimer?.cancel();
    final draftStore = StorageScope.maybeOf(context)?.noteDraftStore;
    await draftStore?.clearDraft();
    _hasUncommittedChanges = false;
    _hasPendingAutosaveWrite = false;
    if (!mounted) return;
    Navigator.of(context).pop<String>(null);
  }

  Future<void> _capturePhotosIntoNote() async {
    final version = _templateVersion;
    if (version == null || _saving) return;

    final trainResult = widget.onCapturePhotos != null
        ? await widget.onCapturePhotos!(context)
        : await Navigator.of(context).pushNamed<PageTrainResult>(
            AppRoutes.pageTrain,
          );
    if (trainResult == null || !mounted) return;

    const coordinator = CaptureToTemplateCoordinator();
    final noteId = _existingNote?.id ?? UuidV7.generate();
    final ingestion = await coordinator.runFromPageTrainResult(
      result: trainResult,
      template: version,
      noteId: noteId,
      patient: ActivePatientScope.maybeOf(context)?.patient,
    );
    if (!mounted) return;
    if (!ingestion.isDone || ingestion.fragments.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              ingestion.errorMessage ??
                  'No se pudo extraer texto de las fotos capturadas.',
            ),
          ),
        );
      return;
    }

    final now = DateTime.now().toUtc();
    final currentNote = Note(
      id: noteId,
      patientId: _patientId,
      encounterId: _encounterId,
      templateId: version.templateId,
      templateVersion: version.version,
      contractVersion: kNoteContractVersion,
      title: _titleController.text.trim(),
      status: _status,
      values: _buildFieldValues(version),
      createdAt: _existingNote?.createdAt ?? now,
      updatedAt: now,
    );

    final previewCtrl = NotebookController(
      note: currentNote,
      template: version,
      fragments: const [],
    );
    try {
      await previewCtrl.ingestFragments(
        ingestion.fragments,
        precomputedMap: ingestion.fieldMap,
        piiMapping: ingestion.egress?.mapping,
        usedServer: ingestion.telemetry.usedServer,
      );
      if (!mounted) return;

      final reviewFields = <String>{
        ...previewCtrl.needsReview,
        for (final f in previewCtrl.fragments)
          if (f.fieldKey != null && previewCtrl.fragmentNeedsReview(f))
            f.fieldKey!,
      };
      final provenance = <String, String>{
        for (final f in previewCtrl.fragments)
          f.id: previewCtrl.provenanceLabelFor(f),
      };

      final previewResult =
          await Navigator.of(context).push<NotebookPreviewResult>(
        MaterialPageRoute(
          builder: (_) => NotebookPreviewScreen(
            template: version,
            initialTitle: _titleController.text.trim().isEmpty
                ? '${version.title} (OCR)'
                : _titleController.text.trim(),
            initialNote: previewCtrl.note,
            fragments: previewCtrl.fragments,
            reviewFieldKeys: reviewFields,
            provenanceByFragmentId: provenance,
          ),
        ),
      );
      if (!mounted || previewResult == null) return;

      if (previewResult.fieldOverrides.isNotEmpty) {
        previewCtrl.applyFieldOverrides(previewResult.fieldOverrides);
      }

      setState(() {
        if (previewResult.title.isNotEmpty &&
            _titleController.text.trim().isEmpty) {
          _titleController.text = previewResult.title;
        }
        for (final fieldValue in previewCtrl.note.values) {
          _fieldValues[fieldValue.fieldKey] = fieldValue.value;
          _initialSources[fieldValue.fieldKey] = fieldValue.source;
          final textCtrl = _fieldControllers[fieldValue.fieldKey];
          if (textCtrl != null && fieldValue.value != null) {
            textCtrl.text = '${fieldValue.value}';
          }
        }
        _markDirtyAndScheduleAutosave();
      });

      if (previewResult.saved && previewResult.status != null) {
        setState(() => _status = previewResult.status!);
        await _save();
      }
    } finally {
      previewCtrl.dispose();
    }
  }

  Future<void> _handleExitAttempt() async {
    if (_saving) return;
    if (!_hasUncommittedChanges) {
      if (mounted) Navigator.of(context).pop<String>(null);
      return;
    }

    final choice = await showDialog<_ExitChoice>(
      context: context,
      builder: (dialogContext) {
        final scheme = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: const Text('Cambios sin guardar'),
          content: Text(
            _isEditingExisting
                ? 'La nota original sigue intacta. Puedes guardar los cambios, '
                      'conservar la copia temporal para seguir luego o descartarlos.'
                : 'Puedes guardar esta nota ahora, conservar la copia temporal '
                      'para continuar luego o descartarla.',
          ),
          actions: [
            TextButton(
              key: const ValueKey('editor_exit_discard'),
              style: TextButton.styleFrom(foregroundColor: scheme.error),
              onPressed: () =>
                  Navigator.of(dialogContext).pop(_ExitChoice.discard),
              child: const Text('Descartar cambios'),
            ),
            TextButton(
              key: const ValueKey('editor_exit_keep_copy'),
              onPressed: () =>
                  Navigator.of(dialogContext).pop(_ExitChoice.keepTempCopy),
              child: const Text('Conservar copia'),
            ),
            TextButton(
              key: const ValueKey('editor_exit_cancel'),
              onPressed: () =>
                  Navigator.of(dialogContext).pop(_ExitChoice.stay),
              child: const Text('Seguir editando'),
            ),
            FilledButton(
              key: const ValueKey('editor_exit_save'),
              onPressed: () =>
                  Navigator.of(dialogContext).pop(_ExitChoice.save),
              child: const Text('Guardar'),
            ),
          ],
        );
      },
    );

    if (!mounted || choice == null || choice == _ExitChoice.stay) return;

    switch (choice) {
      case _ExitChoice.save:
        await _save();
      case _ExitChoice.keepTempCopy:
        _autosaveTimer?.cancel();
        if (_hasPendingAutosaveWrite ||
            _autosaveState != _AutosaveState.saved) {
          await _performAutoSave();
        }
        _hasUncommittedChanges = false;
        if (mounted) Navigator.of(context).pop<String>(null);
      case _ExitChoice.discard:
        await _discardAndExit();
      case _ExitChoice.stay:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_hasUncommittedChanges && !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        unawaited(_handleExitAttempt());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_isEditingExisting ? 'Editar nota' : 'Nueva nota'),
          actions: [
            if (!_loading && _templateVersion != null)
              IconButton(
                key: const ValueKey('editor_capture_photos_button'),
                tooltip: 'Llenar desde fotos (OCR)',
                icon: const Icon(Icons.document_scanner_outlined),
                onPressed: _saving ? null : _capturePhotosIntoNote,
              ),
            IconButton(
              key: const ValueKey('native_dictation_hint'),
              tooltip: 'Dictado por voz',
              icon: const Icon(Icons.keyboard_voice_outlined),
              onPressed: () {
                ScaffoldMessenger.of(context)
                  ..hideCurrentSnackBar()
                  ..showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Usa el micrófono del teclado del sistema o del '
                        'navegador para dictar. No descarga modelos ni exige '
                        'activar el ASR local.',
                      ),
                    ),
                  );
              },
            ),
            if (!_loading && _templateVersion != null)
              Padding(
                padding: const EdgeInsets.only(right: AppSpacing.xs),
                child: TextButton.icon(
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
              ),
          ],
        ),
        body: _buildBody(context),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) {
      return const AppLoadingState(message: 'Cargando plantilla clínica...');
    }

    if (_error != null && _templateVersion == null) {
      return AppErrorState(
        title: 'No se pudo abrir el editor',
        message: _error!,
        onRetry: _loadInitialData,
      );
    }

    final version = _templateVersion!;
    final sections = version.orderedSections;
    final orphanFields = version.fieldsForSection(null);
    final progress = NoteEditorValidator.countRequiredProgress(
      version,
      _fieldValues,
      rawTexts: _collectRawTexts(),
    );

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: AppSpacing.contentMaxWidth),
        child: Form(
          key: _formKey,
          child: ListView(
            padding: AppSpacing.screenPadding,
            children: [
              _buildStatusStrip(context, progress),
              const SizedBox(height: AppSpacing.sm),
              if (_resumedFromDraft) ...[
                const AppInlineBanner(
                  tone: AppBannerTone.info,
                  title: 'Copia temporal recuperada',
                  message:
                      'Se restauraron los cambios autoguardados. Pulsa Guardar para confirmar o Atrás → Descartar para revertir.',
                ),
                const SizedBox(height: AppSpacing.sm),
              ],
              if (_validationSummary != null) ...[
                AppInlineBanner(
                  key: const ValueKey('note_validation_summary'),
                  message: _validationSummary!,
                  tone: AppBannerTone.error,
                ),
                const SizedBox(height: AppSpacing.sm),
              ],
              if (_error != null) ...[
                AppInlineBanner(message: _error!, tone: AppBannerTone.error),
                const SizedBox(height: AppSpacing.sm),
              ],
              AppSectionCard(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      key: const ValueKey('note_title_field'),
                      controller: _titleController,
                      textCapitalization: TextCapitalization.sentences,
                      keyboardType: TextInputType.multiline,
                      enableSuggestions: true,
                      autocorrect: true,
                      decoration: InputDecoration(
                        labelText: 'Título de la nota *',
                        helperText: '${version.title} · v${version.version}',
                      ),
                      onChanged: (_) => setState(_markDirtyAndScheduleAutosave),
                      validator: NoteEditorValidator.validateTitle,
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      'Estado',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    SegmentedButton<NoteStatus>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment<NoteStatus>(
                          value: NoteStatus.draft,
                          icon: Icon(Icons.edit_note_outlined, size: 18),
                          label: Text('Borrador'),
                        ),
                        ButtonSegment<NoteStatus>(
                          value: NoteStatus.finalized,
                          icon: Icon(Icons.task_alt_outlined, size: 18),
                          label: Text('Finalizada'),
                        ),
                      ],
                      selected: {_status},
                      onSelectionChanged: (selection) {
                        if (selection.isNotEmpty) {
                          setState(() {
                            _status = selection.first;
                            _markDirtyAndScheduleAutosave();
                          });
                        }
                      },
                    ),
                  ],
                ),
              ),
              if (orphanFields.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.sectionGap),
                _buildFieldsCard(orphanFields),
              ],
              for (final section in sections) ...[
                const SizedBox(height: AppSpacing.sectionGap),
                AppSectionHeader(
                  title: section.title,
                  subtitle: section.description,
                ),
                _buildFieldsCard(version.fieldsForSection(section.key)),
              ],
              const SizedBox(height: AppSpacing.lg),
              FilledButton.icon(
                key: const ValueKey('save_note_button'),
                onPressed: _saving ? null : _save,
                icon: const Icon(Icons.save_outlined),
                label: Text(
                  _isEditingExisting ? 'Guardar cambios' : 'Guardar nota',
                ),
              ),
              if (_hasUncommittedChanges) ...[
                const SizedBox(height: AppSpacing.xs),
                TextButton(
                  key: const ValueKey('discard_note_changes_button'),
                  onPressed: _saving ? null : _discardAndExit,
                  child: const Text('Descartar cambios'),
                ),
              ],
              const SizedBox(height: AppSpacing.xl),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatusStrip(
    BuildContext context,
    RequiredFieldsProgress progress,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final semantic = MedNexoSemanticColors.of(context);

    final (icon, label, fg, bg) = switch (_autosaveState) {
      _AutosaveState.idle => (
        Icons.check_circle_outline,
        'Sin cambios',
        scheme.onSurfaceVariant,
        semantic.surfaceSubtle,
      ),
      _AutosaveState.dirty => (
        Icons.edit_outlined,
        'Cambios sin guardar',
        semantic.onWarningContainer,
        semantic.warningContainer,
      ),
      _AutosaveState.saving => (
        Icons.sync,
        'Autoguardando...',
        semantic.onInfoContainer,
        semantic.infoContainer,
      ),
      _AutosaveState.saved => (
        Icons.cloud_done_outlined,
        _lastAutosavedAt != null
            ? 'Copia temporal · ${_formatTimeOnly(_lastAutosavedAt!)}'
            : 'Copia temporal guardada',
        semantic.onSuccessContainer,
        semantic.successContainer,
      ),
      _AutosaveState.error => (
        Icons.error_outline,
        'Error al autoguardar',
        scheme.onErrorContainer,
        scheme.errorContainer,
      ),
    };

    return Wrap(
      spacing: AppSpacing.xs,
      runSpacing: AppSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        InkWell(
          key: const ValueKey('note_autosave_status_pill'),
          borderRadius: AppRadius.pillAll,
          onTap: _autosaveState == _AutosaveState.error
              ? () => unawaited(_performAutoSave())
              : null,
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.xxs + 1,
            ),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: AppRadius.pillAll,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14, color: fg),
                const SizedBox(width: AppSpacing.xxs + 2),
                Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (progress.total > 0)
          Container(
            key: const ValueKey('note_required_progress_pill'),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.xxs + 1,
            ),
            decoration: BoxDecoration(
              color: progress.isComplete
                  ? semantic.successContainer
                  : semantic.surfaceSubtle,
              borderRadius: AppRadius.pillAll,
            ),
            child: Text(
              progress.isComplete
                  ? 'Obligatorios completos (${progress.filled}/${progress.total})'
                  : 'Obligatorios: ${progress.filled}/${progress.total}',
              style: theme.textTheme.labelSmall?.copyWith(
                color: progress.isComplete
                    ? semantic.onSuccessContainer
                    : scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildFieldsCard(List<FieldDefinition> fields) {
    if (fields.isEmpty) return const SizedBox.shrink();
    return AppSectionCard(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < fields.length; i++) ...[
            if (i > 0) const SizedBox(height: AppSpacing.md),
            NoteFieldInput(
              field: fields[i],
              value: _fieldValues[fields[i].key],
              textController: _fieldControllers[fields[i].key],
              enforceRequired: _status == NoteStatus.finalized,
              onChanged: (next) {
                setState(() {
                  _fieldValues[fields[i].key] = next;
                  _markDirtyAndScheduleAutosave();
                });
              },
            ),
          ],
        ],
      ),
    );
  }

  static String _formatTimeOnly(DateTime dt) {
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }
}

enum _ExitChoice { save, keepTempCopy, discard, stay }
