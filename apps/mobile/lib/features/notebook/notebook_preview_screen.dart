import 'package:flutter/material.dart';

import '../../design_system/design_system.dart';
import '../../templates/models/field_definition.dart';
import '../../templates/models/field_type.dart';
import '../../templates/models/note_fragment.dart';
import '../../templates/models/note_models.dart';
import '../../templates/models/template_models.dart';
import '../notes/note_editor_validator.dart';
import '../notes/note_field_widgets.dart';

/// Resultado al salir de [NotebookPreviewScreen].
///
/// Cuando [saved] es `false`, el usuario volvió a la libreta; [title] y
/// [fieldOverrides] conservan todas las correcciones inline realizadas.
class NotebookPreviewResult {
  const NotebookPreviewResult({
    required this.saved,
    required this.title,
    required this.fieldOverrides,
    this.status,
  });

  final bool saved;
  final String title;
  final Map<String, Object?> fieldOverrides;
  final NoteStatus? status;
}

/// Callback de persistencia invocado al guardar borrador o finalizar (#217).
typedef PreviewCommitCallback = Future<void> Function({
  required String title,
  required NoteStatus status,
  required Map<String, Object?> fieldOverrides,
});

/// Vista previa editable por sección/campo antes de guardar la nota (#217).
///
/// Permite:
/// - editar inline cualquier campo de la plantilla (los 8 [FieldType]);
/// - comparar cada campo contra los fragmentos originales (diff/procedencia);
/// - validar requeridos, tipos y rangos con [NoteEditorValidator];
/// - guardar como borrador o finalizar la nota;
/// - volver a la libreta conservando todas las ediciones.
class NotebookPreviewScreen extends StatefulWidget {
  const NotebookPreviewScreen({
    super.key,
    required this.template,
    required this.initialTitle,
    required this.initialNote,
    required this.fragments,
    this.reviewFieldKeys = const {},
    this.provenanceByFragmentId = const {},
    this.onCommit,
  });

  final TemplateVersion template;
  final String initialTitle;
  final Note initialNote;
  final List<NoteFragment> fragments;
  final Set<String> reviewFieldKeys;
  final Map<String, String> provenanceByFragmentId;
  final PreviewCommitCallback? onCommit;

  @override
  State<NotebookPreviewScreen> createState() => _NotebookPreviewScreenState();
}

class _NotebookPreviewScreenState extends State<NotebookPreviewScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleController;
  final Map<String, TextEditingController> _fieldControllers = {};
  final Map<String, Object?> _initialValues = {};
  final Map<String, Object?> _values = {};
  final Map<String, Object?> _overrides = {};

  bool _showSourceDiff = true;
  bool _enforceRequired = false;
  bool _saving = false;
  String? _validationBanner;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.initialTitle);
    for (final field in widget.template.orderedFields) {
      final initial = widget.initialNote.valueByKey(field.key)?.value;
      _initialValues[field.key] = initial;
      _values[field.key] = initial;
      if (field.type == FieldType.text ||
          field.type == FieldType.multiline ||
          field.type == FieldType.number) {
        final text = initial == null
            ? ''
            : (initial is num &&
                    field.type == FieldType.number &&
                    field.validation?.integer == true &&
                    initial == initial.roundToDouble())
                ? '${initial.toInt()}'
                : '$initial';
        _fieldControllers[field.key] = TextEditingController(text: text);
      }
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    for (final ctrl in _fieldControllers.values) {
      ctrl.dispose();
    }
    super.dispose();
  }

  Map<String, String> _collectRawTexts() => {
        for (final entry in _fieldControllers.entries)
          entry.key: entry.value.text,
      };

  List<NoteFragment> _fragmentsForField(String fieldKey) {
    return widget.fragments
        .where((f) => !f.isDeleted && f.fieldKey == fieldKey)
        .toList(growable: false);
  }

  List<NoteFragment> get _unassignedFragments => widget.fragments
      .where((f) => !f.isDeleted && f.fieldKey == null)
      .toList(growable: false);

  bool _isFieldModified(String fieldKey) {
    if (!_overrides.containsKey(fieldKey)) return false;
    return '${_overrides[fieldKey] ?? ''}' !=
        '${_initialValues[fieldKey] ?? ''}';
  }

  void _onFieldChanged(FieldDefinition field, Object? next) {
    setState(() {
      _values[field.key] = next;
      _overrides[field.key] = next;
      _validationBanner = null;
      _saveError = null;
    });
  }

  void _returnToNotebook() {
    if (_saving) return;
    Navigator.of(context).pop(
      NotebookPreviewResult(
        saved: false,
        title: _titleController.text.trim(),
        fieldOverrides: Map<String, Object?>.of(_overrides),
      ),
    );
  }

  Future<void> _commit(NoteStatus status) async {
    if (_saving) return;
    final enforceRequired = status == NoteStatus.finalized;
    setState(() {
      _enforceRequired = enforceRequired;
      _validationBanner = null;
      _saveError = null;
    });

    final errors = NoteEditorValidator.validateAll(
      widget.template,
      title: _titleController.text,
      values: _values,
      rawTexts: _collectRawTexts(),
      enforceRequired: enforceRequired,
    );
    // Dispara validación visual en todos los FormField hijos.
    _formKey.currentState?.validate();

    if (errors.isNotEmpty) {
      setState(() {
        _validationBanner = enforceRequired
            ? 'Corrige ${errors.length} campo(s) antes de finalizar la nota.'
            : 'Corrige ${errors.length} campo(s) con formato inválido antes de guardar.';
      });
      return;
    }

    setState(() => _saving = true);
    try {
      final cleanTitle = _titleController.text.trim();
      if (widget.onCommit != null) {
        await widget.onCommit!(
          title: cleanTitle,
          status: status,
          fieldOverrides: Map<String, Object?>.of(_overrides),
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(
        NotebookPreviewResult(
          saved: true,
          title: cleanTitle,
          status: status,
          fieldOverrides: Map<String, Object?>.of(_overrides),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = 'No se pudo guardar la nota: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final sections = widget.template.orderedSections;
    final orphanFields = widget.template.fieldsForSection(null);
    final progress = NoteEditorValidator.countRequiredProgress(
      widget.template,
      _values,
      rawTexts: _collectRawTexts(),
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _returnToNotebook();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            key: const ValueKey('preview_back_to_notebook'),
            tooltip: 'Volver a la libreta',
            icon: const Icon(Icons.arrow_back),
            onPressed: _returnToNotebook,
          ),
          title: const Text('Vista previa y corrección'),
          actions: [
            IconButton(
              key: const ValueKey('preview_toggle_diff'),
              tooltip: _showSourceDiff
                  ? 'Ocultar origen de fragmentos'
                  : 'Mostrar origen de fragmentos',
              icon: Icon(
                _showSourceDiff
                    ? Icons.compare_arrows
                    : Icons.compare_arrows_outlined,
                color: _showSourceDiff ? scheme.primary : null,
              ),
              onPressed: () =>
                  setState(() => _showSourceDiff = !_showSourceDiff),
            ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.xs,
              AppSpacing.md,
              AppSpacing.sm,
            ),
            decoration: BoxDecoration(
              color: scheme.surface,
              border: Border(
                top: BorderSide(color: scheme.outlineVariant),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const ValueKey('preview_save_draft_button'),
                    onPressed:
                        _saving ? null : () => _commit(NoteStatus.draft),
                    icon: const Icon(Icons.save_outlined, size: 18),
                    label: const Text('Borrador'),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: FilledButton.icon(
                    key: const ValueKey('preview_finalize_button'),
                    onPressed:
                        _saving ? null : () => _commit(NoteStatus.finalized),
                    icon: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.check_circle_outline, size: 18),
                    label: const Text('Finalizar'),
                  ),
                ),
              ],
            ),
          ),
        ),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints:
                const BoxConstraints(maxWidth: AppSpacing.contentMaxWidth),
            child: Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.md,
                  AppSpacing.sm,
                  AppSpacing.md,
                  AppSpacing.xl,
                ),
                children: [
                  if (_validationBanner != null) ...[
                    AppInlineBanner(
                      key: const ValueKey('preview_validation_banner'),
                      tone: AppBannerTone.error,
                      icon: Icons.error_outline,
                      message: _validationBanner!,
                    ),
                    const SizedBox(height: AppSpacing.sm),
                  ],
                  if (_saveError != null) ...[
                    AppInlineBanner(
                      tone: AppBannerTone.error,
                      icon: Icons.error_outline,
                      message: _saveError!,
                    ),
                    const SizedBox(height: AppSpacing.sm),
                  ],
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  widget.template.title,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    color: scheme.primary,
                                  ),
                                ),
                              ),
                              if (progress.total > 0)
                                Text(
                                  'Obligatorios: ${progress.filled}/${progress.total}',
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: progress.isComplete
                                        ? scheme.primary
                                        : scheme.error,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          TextFormField(
                            key: const ValueKey('preview_title_field'),
                            controller: _titleController,
                            decoration: const InputDecoration(
                              labelText: 'Título de la nota *',
                            ),
                            validator: NoteEditorValidator.validateTitle,
                          ),
                          if (_unassignedFragments.isNotEmpty) ...[
                            const SizedBox(height: AppSpacing.sm),
                            AppInlineBanner(
                              tone: AppBannerTone.warning,
                              icon: Icons.warning_amber_outlined,
                              message:
                                  'Hay ${_unassignedFragments.length} fragmento(s) '
                                  'sin asignar. Puedes volver a la libreta para '
                                  'asignarlos sin perder tus correcciones.',
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  for (final section in sections) ...[
                    _buildSectionCard(
                      context,
                      title: section.title,
                      fields: widget.template.fieldsForSection(section.key),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                  ],
                  if (orphanFields.isNotEmpty)
                    _buildSectionCard(
                      context,
                      title: 'Otros campos',
                      fields: orphanFields,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSectionCard(
    BuildContext context, {
    required String title,
    required List<FieldDefinition> fields,
  }) {
    if (fields.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: AppSpacing.sm),
            for (var i = 0; i < fields.length; i++) ...[
              if (i > 0) const SizedBox(height: AppSpacing.md),
              _buildFieldBlock(context, fields[i]),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFieldBlock(BuildContext context, FieldDefinition field) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final sourceFragments = _fragmentsForField(field.key);
    final modified = _isFieldModified(field.key);
    final needsReview = widget.reviewFieldKeys.contains(field.key);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (modified || needsReview)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Wrap(
              spacing: 6,
              children: [
                if (needsReview)
                  _StatusTag(
                    label: 'Por revisar',
                    icon: Icons.rate_review_outlined,
                    color: scheme.error,
                  ),
                if (modified)
                  _StatusTag(
                    label: 'Editado',
                    icon: Icons.edit_outlined,
                    color: scheme.primary,
                  ),
              ],
            ),
          ),
        NoteFieldInput(
          field: field,
          value: _values[field.key],
          textController: _fieldControllers[field.key],
          enforceRequired: _enforceRequired,
          onChanged: (next) => _onFieldChanged(field, next),
        ),
        if (_showSourceDiff && sourceFragments.isNotEmpty) ...[
          const SizedBox(height: 6),
          Container(
            key: ValueKey('preview_source_${field.key}'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.65),
              borderRadius: AppRadius.smAll,
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Texto original (${sourceFragments.length} fragmento${sourceFragments.length == 1 ? '' : 's'})',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                for (final frag in sourceFragments)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      widget.provenanceByFragmentId[frag.id] != null
                          ? '[${widget.provenanceByFragmentId[frag.id]}] ${frag.text}'
                          : frag.text,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _StatusTag extends StatelessWidget {
  const _StatusTag({
    required this.label,
    required this.icon,
    required this.color,
  });

  final String label;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w600,
                ),
          ),
        ],
      ),
    );
  }
}
