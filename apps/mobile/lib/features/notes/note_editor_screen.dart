import 'package:flutter/material.dart';

import '../../app/state/app_scope.dart';
import '../../design_system/design_system.dart';
import '../../storage/uuid_v7.dart';
import '../../templates/models/field_definition.dart';
import '../../templates/models/field_type.dart';
import '../../templates/models/note_models.dart';
import '../../templates/models/template_models.dart';
import 'note_field_widgets.dart';

/// Pantalla de creación y edición de una nota clínica cifrada local.
class NoteEditorScreen extends StatefulWidget {
  const NoteEditorScreen({
    super.key,
    this.noteId,
    this.templateId,
  });

  final String? noteId;
  final String? templateId;

  bool get isEditing => noteId != null && noteId!.isNotEmpty;

  @override
  State<NoteEditorScreen> createState() => _NoteEditorScreenState();
}

class _NoteEditorScreenState extends State<NoteEditorScreen> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final Map<String, TextEditingController> _fieldControllers = {};
  final Map<String, Object?> _fieldValues = {};

  bool _loading = true;
  bool _saving = false;
  bool _initialized = false;
  String? _error;

  Note? _existingNote;
  TemplateVersion? _templateVersion;
  NoteStatus _status = NoteStatus.draft;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      _loadInitialData();
    }
  }

  @override
  void dispose() {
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
    });

    final storage = StorageScope.maybeOf(context);
    final noteRepo = storage?.noteRepository;
    final templateStore = storage?.templateStore;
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

      if (widget.isEditing) {
        existing = await noteRepo.getNoteById(widget.noteId!);
        if (existing == null) {
          if (!mounted) return;
          setState(() {
            _error = 'La nota solicitada no existe o fue eliminada.';
            _loading = false;
          });
          return;
        }
        version = await templateStore?.getTemplateVersion(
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
        selectedTemplate ??=
            allTemplates.isNotEmpty ? allTemplates.first : null;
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
      _status = existing?.status ?? NoteStatus.draft;
      _titleController.text = existing?.title ??
          '${version.title} — ${formatClinicalTimestamp(DateTime.now(), includeTime: false)}';

      _fieldValues.clear();
      for (final c in _fieldControllers.values) {
        c.dispose();
      }
      _fieldControllers.clear();

      for (final field in version.orderedFields) {
        final existingVal = existing?.valueByKey(field.key)?.value;
        final initialVal = existingVal ?? field.defaultValue;
        _fieldValues[field.key] = initialVal;

        if (field.type == FieldType.text ||
            field.type == FieldType.multiline ||
            field.type == FieldType.number) {
          _fieldControllers[field.key] = TextEditingController(
            text: initialVal == null ? '' : initialVal.toString(),
          );
        }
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

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    final storage = StorageScope.maybeOf(context);
    final noteRepo = storage?.noteRepository;
    final version = _templateVersion;
    if (noteRepo == null || version == null) return;

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final now = DateTime.now().toUtc();
      final values = <NoteFieldValue>[];
      for (final field in version.orderedFields) {
        final raw = _fieldValues[field.key];
        final isEmptyString = raw is String && raw.trim().isEmpty;
        final isEmptyList = raw is List && raw.isEmpty;
        if (raw == null || isEmptyString || isEmptyList) {
          continue;
        }
        final existingSource =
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

      final note = Note(
        id: _existingNote?.id ?? UuidV7.generate(),
        templateId: version.templateId,
        templateVersion: version.version,
        contractVersion: version.contractVersion,
        title: _titleController.text.trim(),
        status: _status,
        values: values,
        createdAt: _existingNote?.createdAt ?? now,
        updatedAt: now,
      );

      await noteRepo.saveNote(note);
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isEditing ? 'Editar nota' : 'Nueva nota'),
        actions: [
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
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) {
      return const AppLoadingState(
        message: 'Cargando plantilla clínica...',
      );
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

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: AppSpacing.contentMaxWidth,
        ),
        child: Form(
          key: _formKey,
          child: ListView(
            padding: AppSpacing.screenPadding,
            children: [
              if (_error != null) ...[
                AppInlineBanner(
                  message: _error!,
                  tone: AppBannerTone.error,
                ),
                const SizedBox(height: AppSpacing.md),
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
                      decoration: InputDecoration(
                        labelText: 'Título de la nota *',
                        helperText: '${version.title} · v${version.version}',
                      ),
                      validator: (v) {
                        if (v == null || v.trim().isEmpty) {
                          return 'Ingresa un título para identificar la nota';
                        }
                        return null;
                      },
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
                          setState(() => _status = selection.first);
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
                  widget.isEditing ? 'Guardar cambios' : 'Guardar nota',
                ),
              ),
              const SizedBox(height: AppSpacing.xl),
            ],
          ),
        ),
      ),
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
                });
              },
            ),
          ],
        ],
      ),
    );
  }
}
