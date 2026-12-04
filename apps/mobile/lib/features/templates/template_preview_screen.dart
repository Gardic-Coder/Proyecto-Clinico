import 'package:flutter/material.dart';

import '../../app/router/app_routes.dart';
import '../../app/state/app_scope.dart';
import '../../design_system/design_system.dart';
import '../../templates/models/field_definition.dart';
import '../../templates/models/template_models.dart';
import 'template_editor_helpers.dart';
import 'template_editor_screen.dart';

/// Vista previa de solo lectura de una plantilla clínica con accesos directos
/// para crear una nota o duplicar/editar la plantilla (#19).
class TemplatePreviewScreen extends StatelessWidget {
  const TemplatePreviewScreen({
    super.key,
    required this.templateId,
  });

  final String templateId;

  Future<void> _duplicateAndEdit(BuildContext context, Template template) async {
    final registry = StorageScope.maybeOf(context)?.templateRegistry;
    if (registry == null) return;
    final newId = generateUserTemplateId();
    final newVersionId = generateTemplateVersionId(newId, 1);
    final duplicated = await registry.duplicateAsUserTemplate(
      sourceTemplateId: template.id,
      newTemplateId: newId,
      newVersionId: newVersionId,
    );
    if (!context.mounted) return;
    await Navigator.of(context).pushReplacementNamed<TemplateEditorResult, void>(
      AppRoutes.templateEditor,
      arguments: TemplateEditorRouteArgs(templateId: duplicated.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final registry = StorageScope.maybeOf(context)?.templateRegistry;
    final template = registry?.byId(templateId);
    final active = template?.activeVersion;

    if (template == null || active == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Plantilla')),
        body: AppErrorState(
          title: 'Plantilla no encontrada',
          message: 'No pudimos cargar la estructura de esta plantilla.',
          secondaryLabel: 'Volver',
          onSecondary: () => Navigator.of(context).pop(),
        ),
      );
    }

    final isSeed = template.origin == TemplateOrigin.seed;
    final sections = active.orderedSections;
    final unsectioned = active.fieldsForSection(null);

    return Scaffold(
      appBar: AppBar(
        title: Text(active.title),
        actions: [
          if (!isSeed && !template.isArchived)
            IconButton(
              tooltip: 'Editar plantilla',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => Navigator.of(context)
                  .pushReplacementNamed<TemplateEditorResult, void>(
                AppRoutes.templateEditor,
                arguments: TemplateEditorRouteArgs(templateId: template.id),
              ),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _duplicateAndEdit(context, template),
                  icon: const Icon(Icons.copy_outlined, size: 18),
                  label: const Text('Duplicar'),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: FilledButton.icon(
                  onPressed: template.isArchived
                      ? null
                      : () => Navigator.of(context).pushNamed<String>(
                            AppRoutes.noteEditor,
                            arguments: NoteEditorRouteArgs(
                              templateId: template.id,
                            ),
                          ),
                  icon: const Icon(Icons.note_add_outlined, size: 18),
                  label: const Text('Usar plantilla'),
                ),
              ),
            ],
          ),
        ),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: AppSpacing.contentMaxWidth,
          ),
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.md),
            children: [
              AppSectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.xs,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: isSeed
                                ? scheme.secondaryContainer
                                : scheme.primaryContainer,
                            borderRadius: AppRadius.smAll,
                          ),
                          child: Text(
                            isSeed ? 'Oficial' : 'Personalizada',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: isSeed
                                  ? scheme.onSecondaryContainer
                                  : scheme.onPrimaryContainer,
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        Text(
                          'v${template.currentVersion} · ${active.fields.length} campos',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    if (active.description != null &&
                        active.description!.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        active.description!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (unsectioned.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.md),
                _PreviewFieldGroup(fields: unsectioned),
              ],
              for (final sec in sections) ...[
                const SizedBox(height: AppSpacing.md),
                Text(sec.title, style: theme.textTheme.titleMedium),
                const SizedBox(height: AppSpacing.xs),
                _PreviewFieldGroup(
                  fields: active.fieldsForSection(sec.key),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PreviewFieldGroup extends StatelessWidget {
  const _PreviewFieldGroup({required this.fields});

  final List<FieldDefinition> fields;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppSectionCard(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Column(
        children: [
          for (final field in fields)
            ListTile(
              dense: true,
              leading: Icon(fieldTypeIcon(field.type), size: 20),
              title: Text(field.required ? '${field.label} *' : field.label),
              subtitle: Text(
                [
                  fieldTypeLabel(field.type),
                  ?field.unit,
                  if (field.options.isNotEmpty)
                    field.options.map((o) => o.label).join(', '),
                ].join(' · '),
                style: theme.textTheme.bodySmall,
              ),
            ),
        ],
      ),
    );
  }
}
