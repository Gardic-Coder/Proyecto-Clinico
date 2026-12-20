import 'package:flutter/material.dart';

import '../../app/state/app_scope.dart';
import '../../design_system/design_system.dart';
import '../../templates/models/field_definition.dart';
import '../../templates/models/field_type.dart';
import '../../templates/models/section_definition.dart';
import '../../templates/models/template_layout.dart';
import '../../templates/models/template_models.dart';
import '../../templates/validation/template_validator.dart';
import '../../templates/versioning/template_versioning.dart';
import 'field_editor_sheet.dart';
import 'template_editor_helpers.dart';

/// Resultado devuelto al guardar una plantilla en [TemplateEditorScreen].
class TemplateEditorResult {
  const TemplateEditorResult({
    required this.templateId,
    required this.createdNewVersion,
  });

  final String templateId;
  final bool createdNewVersion;
}

/// Editor completo de plantillas clínicas personalizadas (#19).
///
/// Soporta creación desde cero, edición de plantillas `user` con Copy-on-Write
/// automático cuando ya tienen notas asociadas, gestión opcional de secciones
/// y reordenamiento/configuración de campos.
class TemplateEditorScreen extends StatefulWidget {
  const TemplateEditorScreen({
    super.key,
    this.templateId,
  });

  final String? templateId;

  @override
  State<TemplateEditorScreen> createState() => _TemplateEditorScreenState();
}

class _TemplateEditorScreenState extends State<TemplateEditorScreen> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();

  bool _initialized = false;
  bool _loading = true;
  bool _saving = false;
  bool _dirty = false;
  bool _hasAssociatedNotes = false;
  String? _loadError;
  String? _validationError;

  Template? _existingTemplate;
  final List<SectionDefinition> _sections = [];
  final List<FieldDefinition> _fields = [];

  bool get _isEditing => widget.templateId != null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      _loadInitial();
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    final storage = StorageScope.maybeOf(context);
    final registry = storage?.templateRegistry;
    final noteRepo = storage?.noteRepository;

    if (storage == null || !storage.isReady || registry == null) {
      setState(() {
        _loading = false;
        _loadError = 'El almacenamiento local cifrado no está disponible.';
      });
      return;
    }

    if (widget.templateId == null) {
      setState(() => _loading = false);
      return;
    }

    final existing = registry.byId(widget.templateId!);
    final active = existing?.activeVersion;
    if (existing == null || active == null) {
      setState(() {
        _loading = false;
        _loadError = 'No se encontró la plantilla solicitada.';
      });
      return;
    }

    if (existing.origin == TemplateOrigin.seed) {
      setState(() {
        _loading = false;
        _loadError =
            'Las plantillas oficiales son de solo lectura. Duplícala primero para personalizarla.';
      });
      return;
    }

    var hasNotes = false;
    if (noteRepo != null) {
      try {
        final notes = await noteRepo.listNotes(templateId: existing.id);
        hasNotes = notes.isNotEmpty;
      } catch (_) {
        hasNotes = false;
      }
    }

    if (!mounted) return;
    _existingTemplate = existing;
    _titleController.text = active.title;
    _descriptionController.text = active.description ?? '';
    _sections
      ..clear()
      ..addAll(active.orderedSections);
    _fields
      ..clear()
      ..addAll(active.orderedFields);
    setState(() {
      _hasAssociatedNotes = hasNotes;
      _loading = false;
    });
  }

  bool get _wouldTriggerCopyOnWrite {
    final existing = _existingTemplate;
    final active = existing?.activeVersion;
    if (!_isEditing || !_hasAssociatedNotes || existing == null || active == null) {
      return false;
    }
    final candidate = _buildDraftVersion(
      templateId: existing.id,
      versionNumber: existing.currentVersion,
      versionId: active.id,
    );
    return const TemplateVersioningService()
        .hasStructuralChanges(active, candidate);
  }

  TemplateVersion _buildDraftVersion({
    required String templateId,
    required int versionNumber,
    required String versionId,
  }) {
    final normalizedSections = [
      for (var i = 0; i < _sections.length; i++)
        _sections[i].copyWith(order: i + 1),
    ];
    final normalizedFields = [
      for (var i = 0; i < _fields.length; i++)
        _fields[i].copyWith(order: i + 1),
    ];
    final active = _existingTemplate?.activeVersion;
    return TemplateVersion(
      id: versionId,
      templateId: templateId,
      version: versionNumber,
      contractVersion: kTemplateContractVersion,
      title: _titleController.text.trim(),
      description: _descriptionController.text.trim().isEmpty
          ? null
          : _descriptionController.text.trim(),
      sections: normalizedSections,
      fields: normalizedFields,
      anchors: active?.anchors ?? const [],
      layout: active?.layout ?? TemplateLayout.defaults,
      sourceImageRef: active?.sourceImageRef,
      sourceText: active?.sourceText,
      createdAt: DateTime.now().toUtc(),
    );
  }

  Future<void> _addOrEditSection({int? index}) async {
    final editing = index != null ? _sections[index] : null;
    final title = await showDialog<String>(
      context: context,
      builder: (_) => _SectionNameDialog(initialTitle: editing?.title),
    );
    if (title == null || title.isEmpty || !mounted) return;

    setState(() {
      if (index != null) {
        _sections[index] = _sections[index].copyWith(title: title);
      } else {
        final usedKeys = _sections.map((s) => s.key).toSet();
        final key = slugifyTemplateKey(
          title,
          existingKeys: usedKeys,
          fallbackPrefix: 'seccion',
        );
        _sections.add(
          SectionDefinition(
            key: key,
            title: title,
            order: _sections.length + 1,
          ),
        );
      }
      _dirty = true;
      _validationError = null;
    });
  }

  void _deleteSection(int index) {
    final removedKey = _sections[index].key;
    setState(() {
      _sections.removeAt(index);
      for (var i = 0; i < _fields.length; i++) {
        if (_fields[i].sectionKey == removedKey) {
          final f = _fields[i];
          _fields[i] = FieldDefinition(
            key: f.key,
            label: f.label,
            order: f.order,
            type: f.type,
            description: f.description,
            placeholder: f.placeholder,
            sectionKey: null,
            subtype: f.subtype,
            required: f.required,
            unit: f.unit,
            pii: f.pii,
            options: f.options,
            validation: f.validation,
            aiHints: f.aiHints,
            defaultValue: f.defaultValue,
          );
        }
      }
      _dirty = true;
    });
  }

  void _moveSection(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _sections.length) return;
    setState(() {
      final item = _sections.removeAt(index);
      _sections.insert(target, item);
      _dirty = true;
    });
  }

  Future<void> _addOrEditField({int? index}) async {
    final editing = index != null ? _fields[index] : null;
    final usedKeys = _fields
        .where((f) => editing == null || f.key != editing.key)
        .map((f) => f.key)
        .toSet();
    final result = await showFieldEditorSheet(
      context,
      initial: editing,
      sections: _sections,
      usedFieldKeys: usedKeys,
      nextOrder: _fields.length + 1,
      lockKey: _isEditing && editing != null,
    );
    if (result == null || !mounted) return;

    setState(() {
      if (index != null) {
        _fields[index] = result;
      } else {
        _fields.add(result);
      }
      _dirty = true;
      _validationError = null;
    });
  }

  void _reorderFields(int oldIndex, int newIndex) {
    setState(() {
      final item = _fields.removeAt(oldIndex);
      _fields.insert(newIndex, item);
      _dirty = true;
    });
  }

  void _deleteField(int index) {
    setState(() {
      _fields.removeAt(index);
      _dirty = true;
    });
  }

  String? _sectionTitle(String? sectionKey) {
    if (sectionKey == null) return null;
    for (final s in _sections) {
      if (s.key == sectionKey) return s.title;
    }
    return null;
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_fields.isEmpty) {
      setState(() {
        _validationError = 'Agrega al menos un campo antes de guardar.';
      });
      return;
    }

    final storage = StorageScope.maybeOf(context);
    final registry = storage?.templateRegistry;
    if (registry == null) return;

    setState(() {
      _saving = true;
      _validationError = null;
    });

    try {
      final now = DateTime.now().toUtc();
      if (_isEditing && _existingTemplate != null) {
        final existing = _existingTemplate!;
        final nextVersion = existing.currentVersion + 1;
        final draft = _buildDraftVersion(
          templateId: existing.id,
          versionNumber: existing.currentVersion,
          versionId: existing.activeVersion?.id ??
              generateTemplateVersionId(existing.id, existing.currentVersion),
        );
        final outcome = await registry.applyEdit(
          templateId: existing.id,
          editedDraft: draft,
          hasAssociatedNotes: _hasAssociatedNotes,
          newVersionId: generateTemplateVersionId(existing.id, nextVersion),
          now: now,
        );
        if (!mounted) return;
        _dirty = false;
        Navigator.of(context).pop(
          TemplateEditorResult(
            templateId: outcome.template.id,
            createdNewVersion: outcome.createdNewVersion,
          ),
        );
      } else {
        final templateId = generateUserTemplateId();
        final versionId = generateTemplateVersionId(templateId, 1);
        final draft = _buildDraftVersion(
          templateId: templateId,
          versionNumber: 1,
          versionId: versionId,
        );
        final created = Template(
          id: templateId,
          origin: TemplateOrigin.user,
          currentVersion: 1,
          createdAt: now,
          updatedAt: now,
          versions: [draft],
        );
        await registry.registerUserTemplate(created, allowOverwriteUser: false);
        if (!mounted) return;
        _dirty = false;
        Navigator.of(context).pop(
          TemplateEditorResult(
            templateId: created.id,
            createdNewVersion: false,
          ),
        );
      }
    } on TemplateValidationException catch (e) {
      if (mounted) {
        setState(() {
          _validationError = e.issues.first.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _validationError = 'No se pudo guardar la plantilla: $e';
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<bool> _confirmDiscardIfDirty() async {
    if (!_dirty) return true;
    final discard = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('¿Descartar cambios?'),
        content: const Text(
          'Tienes cambios sin guardar en esta plantilla. Si sales ahora se perderán.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Seguir editando'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Descartar'),
          ),
        ],
      ),
    );
    return discard == true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return PopScope<TemplateEditorResult>(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final allow = await _confirmDiscardIfDirty();
        if (allow && context.mounted) {
          setState(() => _dirty = false);
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_isEditing ? 'Editar plantilla' : 'Nueva plantilla'),
          actions: [
            if (!_loading && _loadError == null)
              TextButton.icon(
                key: const ValueKey('template_save_button'),
                onPressed: _saving ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check),
                label: const Text('Guardar'),
              ),
          ],
        ),
        body: _loading
            ? const AppLoadingState(message: 'Cargando plantilla...')
            : _loadError != null
                ? AppErrorState(
                    title: 'No se pudo abrir el editor',
                    message: _loadError!,
                    secondaryLabel: 'Volver',
                    onSecondary: () => Navigator.of(context).pop(),
                  )
                : Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: AppSpacing.contentMaxWidth,
                      ),
                      child: Form(
                        key: _formKey,
                        child: ListView(
                          padding: const EdgeInsets.fromLTRB(
                            AppSpacing.md,
                            AppSpacing.md,
                            AppSpacing.md,
                            96,
                          ),
                          children: [
                            if (_wouldTriggerCopyOnWrite) ...[
                              AppInlineBanner(
                                tone: AppBannerTone.info,
                                title:
                                    'Se guardará como v${(_existingTemplate?.currentVersion ?? 1) + 1}',
                                message:
                                    'Esta plantilla ya tiene notas creadas. Al '
                                    'modificar su estructura se conservarán intactas '
                                    'las notas anteriores.',
                              ),
                              const SizedBox(height: AppSpacing.md),
                            ],
                            if (_validationError != null) ...[
                              AppInlineBanner(
                                tone: AppBannerTone.error,
                                message: _validationError!,
                              ),
                              const SizedBox(height: AppSpacing.md),
                            ],
                            AppSectionCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  TextFormField(
                                    key: const ValueKey('template_title_input'),
                                    controller: _titleController,
                                    onChanged: (_) => _dirty = true,
                                    textCapitalization:
                                        TextCapitalization.sentences,
                                    decoration: const InputDecoration(
                                      labelText: 'Nombre de la plantilla *',
                                      hintText:
                                          'Ej. Control Prenatal, Evolución UCI',
                                    ),
                                    validator: (v) {
                                      if (v == null || v.trim().isEmpty) {
                                        return 'Ingresa un nombre para la plantilla.';
                                      }
                                      return null;
                                    },
                                  ),
                                  const SizedBox(height: AppSpacing.sm),
                                  TextFormField(
                                    key: const ValueKey(
                                      'template_description_input',
                                    ),
                                    controller: _descriptionController,
                                    onChanged: (_) => _dirty = true,
                                    maxLines: 2,
                                    textCapitalization:
                                        TextCapitalization.sentences,
                                    decoration: const InputDecoration(
                                      labelText: 'Descripción breve (opcional)',
                                      hintText:
                                          'Cuándo y para qué usar este formato clínico',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: AppSpacing.lg),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Secciones (opcional)',
                                    style: theme.textTheme.titleMedium,
                                  ),
                                ),
                                TextButton.icon(
                                  key: const ValueKey('add_section_button'),
                                  onPressed: () => _addOrEditSection(),
                                  icon: const Icon(Icons.add, size: 18),
                                  label: const Text('Sección'),
                                ),
                              ],
                            ),
                            if (_sections.isEmpty)
                              Text(
                                'Agrupa campos por bloques clínicos (ej. Subjetivo, Objetivo, Plan).',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              )
                            else
                              AppSectionCard(
                                padding: const EdgeInsets.symmetric(
                                  vertical: AppSpacing.xs,
                                ),
                                child: Column(
                                  children: [
                                    for (var i = 0; i < _sections.length; i++)
                                      ListTile(
                                        dense: true,
                                        title: Text(_sections[i].title),
                                        trailing: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            IconButton(
                                              tooltip: 'Subir sección',
                                              icon: const Icon(
                                                Icons.arrow_upward,
                                                size: 18,
                                              ),
                                              onPressed: i == 0
                                                  ? null
                                                  : () => _moveSection(i, -1),
                                            ),
                                            IconButton(
                                              tooltip: 'Bajar sección',
                                              icon: const Icon(
                                                Icons.arrow_downward,
                                                size: 18,
                                              ),
                                              onPressed:
                                                  i == _sections.length - 1
                                                      ? null
                                                      : () =>
                                                          _moveSection(i, 1),
                                            ),
                                            IconButton(
                                              tooltip: 'Renombrar sección',
                                              icon: const Icon(
                                                Icons.edit_outlined,
                                                size: 18,
                                              ),
                                              onPressed: () =>
                                                  _addOrEditSection(index: i),
                                            ),
                                            IconButton(
                                              tooltip: 'Eliminar sección',
                                              icon: Icon(
                                                Icons.delete_outline,
                                                size: 18,
                                                color: scheme.error,
                                              ),
                                              onPressed: () =>
                                                  _deleteSection(i),
                                            ),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            const SizedBox(height: AppSpacing.lg),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Campos (${_fields.length})',
                                    style: theme.textTheme.titleMedium,
                                  ),
                                ),
                                FilledButton.tonalIcon(
                                  key: const ValueKey('add_field_button'),
                                  onPressed: () => _addOrEditField(),
                                  icon: const Icon(Icons.add, size: 18),
                                  label: const Text('Agregar campo'),
                                ),
                              ],
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            if (_fields.isEmpty)
                              AppSectionCard(
                                child: Column(
                                  children: [
                                    Icon(
                                      Icons.playlist_add_outlined,
                                      size: 32,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                    const SizedBox(height: AppSpacing.xs),
                                    Text(
                                      'Aún no has agregado campos',
                                      style: theme.textTheme.titleSmall,
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Pulsa «Agregar campo» para definir textos, números, fechas, selecciones o casillas.',
                                      textAlign: TextAlign.center,
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            else
                              ReorderableListView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                buildDefaultDragHandles: false,
                                itemCount: _fields.length,
                                onReorderItem: _reorderFields,
                                itemBuilder: (context, index) {
                                  final field = _fields[index];
                                  final secName =
                                      _sectionTitle(field.sectionKey);
                                  final metaParts = <String>[
                                    fieldTypeLabel(field.type),
                                    ?field.unit,
                                    if (field.options.isNotEmpty)
                                      '${field.options.length} opciones',
                                    ?secName,
                                  ];
                                  return Padding(
                                    key: ValueKey('field_tile_${field.key}'),
                                    padding: const EdgeInsets.only(
                                      bottom: AppSpacing.xs,
                                    ),
                                    child: AppSectionCard(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: AppSpacing.xs,
                                        vertical: AppSpacing.xxs,
                                      ),
                                      child: ListTile(
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                          horizontal: AppSpacing.xs,
                                        ),
                                        leading: ReorderableDragStartListener(
                                          index: index,
                                          child: const Padding(
                                            padding: EdgeInsets.all(4),
                                            child: Icon(Icons.drag_handle),
                                          ),
                                        ),
                                        title: Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                field.required
                                                    ? '${field.label} *'
                                                    : field.label,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          ],
                                        ),
                                        subtitle: Text(
                                          metaParts.join(' · '),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        trailing: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            IconButton(
                                              tooltip: 'Editar campo',
                                              icon: const Icon(
                                                Icons.edit_outlined,
                                                size: 20,
                                              ),
                                              onPressed: () =>
                                                  _addOrEditField(index: index),
                                            ),
                                            IconButton(
                                              tooltip: 'Eliminar campo',
                                              icon: Icon(
                                                Icons.delete_outline,
                                                size: 20,
                                                color: scheme.error,
                                              ),
                                              onPressed: () =>
                                                  _deleteField(index),
                                            ),
                                          ],
                                        ),
                                        onTap: () =>
                                            _addOrEditField(index: index),
                                      ),
                                    ),
                                  );
                                },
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

class _SectionNameDialog extends StatefulWidget {
  const _SectionNameDialog({this.initialTitle});

  final String? initialTitle;

  @override
  State<_SectionNameDialog> createState() => _SectionNameDialogState();
}

class _SectionNameDialogState extends State<_SectionNameDialog> {
  late final TextEditingController _controller;

  bool get _isEditing => widget.initialTitle != null;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialTitle ?? '');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final val = _controller.text.trim();
    if (val.isEmpty) return;
    Navigator.of(context).pop(val);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_isEditing ? 'Renombrar sección' : 'Nueva sección'),
      content: TextField(
        key: const ValueKey('section_title_input'),
        controller: _controller,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(
          labelText: 'Nombre de la sección',
          hintText: 'Ej. Subjetivo, Examen físico, Plan',
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          key: const ValueKey('section_save_button'),
          onPressed: _submit,
          child: Text(_isEditing ? 'Guardar' : 'Agregar'),
        ),
      ],
    );
  }
}
