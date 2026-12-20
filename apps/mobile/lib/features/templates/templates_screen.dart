import 'package:flutter/material.dart';

import '../../app/router/app_routes.dart';
import '../../app/state/app_scope.dart';
import '../../design_system/design_system.dart';
import '../../platform/storage/clinical_storage.dart';
import '../../templates/models/template_models.dart';
import 'template_editor_helpers.dart';

enum _TemplateFilter { all, seeds, user, archived }

/// Vista principal de gestión de plantillas clínicas.
///
/// Permite buscar, filtrar (base/personalizadas/archivadas), duplicar una
/// plantilla existente para adaptarla a un documento propio (DOCX/PDF) y
/// editar plantillas personalizadas mediante clasificación de campos.
class TemplatesScreen extends StatefulWidget {
  const TemplatesScreen({super.key});

  @override
  State<TemplatesScreen> createState() => _TemplatesScreenState();
}

class _TemplatesScreenState extends State<TemplatesScreen> {
  final _searchController = TextEditingController();
  ClinicalStorage? _attachedStorage;
  _TemplateFilter _filter = _TemplateFilter.all;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final storage = StorageScope.maybeOf(context);
    if (_attachedStorage != storage) {
      _attachedStorage?.removeListener(_onStorageChanged);
      _attachedStorage = storage;
      _attachedStorage?.addListener(_onStorageChanged);
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _attachedStorage?.removeListener(_onStorageChanged);
    super.dispose();
  }

  void _onStorageChanged() {
    if (mounted) setState(() {});
  }

  List<Template> _filteredTemplates() {
    final registry = _attachedStorage?.templateRegistry;
    if (registry == null) return const [];

    final query = _searchController.text.trim();
    final includeArchived = _filter == _TemplateFilter.archived;
    final candidates = query.isEmpty
        ? registry.all(includeArchived: includeArchived)
        : registry.search(query, includeArchived: includeArchived);

    return switch (_filter) {
      _TemplateFilter.all => candidates,
      _TemplateFilter.seeds => candidates
          .where((t) => t.origin == TemplateOrigin.seed)
          .toList(growable: false),
      _TemplateFilter.user => candidates
          .where((t) => t.origin == TemplateOrigin.user && !t.isArchived)
          .toList(growable: false),
      _TemplateFilter.archived =>
        candidates.where((t) => t.isArchived).toList(growable: false),
    };
  }

  bool _hasArchivedTemplates() {
    final registry = _attachedStorage?.templateRegistry;
    if (registry == null) return false;
    return registry.userTemplates(includeArchived: true).any((t) => t.isArchived);
  }

  Future<void> _openEditTemplate(Template template) async {
    await Navigator.of(context).pushNamed<bool>(
      AppRoutes.templateFormatClassifier,
      arguments: TemplateFormatClassifierRouteArgs(templateId: template.id),
    );
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _duplicateTemplate(Template source) async {
    final registry = _attachedStorage?.templateRegistry;
    if (registry == null) return;
    final newId = generateUserTemplateId();
    final newVersionId = generateTemplateVersionId(newId, 1);
    final duplicated = await registry.duplicateAsUserTemplate(
      sourceTemplateId: source.id,
      newTemplateId: newId,
      newVersionId: newVersionId,
    );
    if (!mounted) return;
    setState(() {});
    await _openEditTemplate(duplicated);
  }

  Future<void> _archiveOrDeleteTemplate(Template template) async {
    final registry = _attachedStorage?.templateRegistry;
    final noteRepo = _attachedStorage?.noteRepository;
    if (registry == null) return;

    final existingNotes = noteRepo == null
        ? const <Object>[]
        : await noteRepo.listNotes(templateId: template.id);
    if (!mounted) return;

    final hasNotes = existingNotes.isNotEmpty;
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(hasNotes ? 'Archivar plantilla' : 'Archivar o eliminar'),
        content: Text(
          hasNotes
              ? 'Esta plantilla tiene ${existingNotes.length} '
                  '${existingNotes.length == 1 ? 'nota asociada' : 'notas asociadas'}. '
                  'Solo se puede archivar para conservar la lectura histórica.'
              : 'Puedes archivar la plantilla para ocultarla o eliminarla '
                  'definitivamente ya que no tiene notas asociadas.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancelar'),
          ),
          if (!hasNotes)
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop('delete'),
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(dialogContext).colorScheme.error,
              ),
              child: const Text('Eliminar'),
            ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop('archive'),
            child: const Text('Archivar'),
          ),
        ],
      ),
    );

    if (action == null || !mounted) return;
    if (action == 'delete') {
      await registry.removeUserTemplate(template.id);
    } else {
      await registry.archiveUserTemplate(template.id);
    }
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            action == 'delete'
                ? 'Plantilla eliminada.'
                : 'Plantilla archivada.',
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final storageReady = _attachedStorage?.isReady == true;
    if (!storageReady) {
      return const AppEmptyState(
        icon: Icons.view_list_outlined,
        badgeText: 'SOAP · Evolución · Ingreso',
        title: 'Plantillas clínicas',
        description: 'Gestiona plantillas SOAP, evolución e ingreso listas '
            'para registrar historias de forma consistente.',
      );
    }

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final templates = _filteredTemplates();
    final hasArchived = _hasArchivedTemplates();
    final hasActiveFilters =
        _searchController.text.trim().isNotEmpty ||
        _filter != _TemplateFilter.all;

    return Scaffold(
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
                    TextField(
                      key: const ValueKey('templates_search_field'),
                      controller: _searchController,
                      onChanged: (_) => setState(() {}),
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: 'Buscar plantillas clínicas...',
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: _searchController.text.isNotEmpty
                            ? IconButton(
                                tooltip: 'Limpiar búsqueda',
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() {});
                                },
                              )
                            : null,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs + 2),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          ChoiceChip(
                            label: const Text('Todas'),
                            selected: _filter == _TemplateFilter.all,
                            onSelected: (_) =>
                                setState(() => _filter = _TemplateFilter.all),
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          ChoiceChip(
                            label: const Text('Base'),
                            selected: _filter == _TemplateFilter.seeds,
                            onSelected: (_) =>
                                setState(() => _filter = _TemplateFilter.seeds),
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          ChoiceChip(
                            label: const Text('Personalizadas'),
                            selected: _filter == _TemplateFilter.user,
                            onSelected: (_) =>
                                setState(() => _filter = _TemplateFilter.user),
                          ),
                          if (hasArchived ||
                              _filter == _TemplateFilter.archived) ...[
                            const SizedBox(width: AppSpacing.xs),
                            ChoiceChip(
                              label: const Text('Archivadas'),
                              selected: _filter == _TemplateFilter.archived,
                              onSelected: (_) => setState(
                                () => _filter = _TemplateFilter.archived,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs + 2),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm + 2,
                        vertical: AppSpacing.xs + 2,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer.withValues(alpha: 0.55),
                        borderRadius: AppRadius.mdAll,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.auto_awesome_outlined,
                            size: 16,
                            color: scheme.primary,
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          Expanded(
                            child: Text(
                              'Duplica una plantilla base y carga tu propio '
                              'archivo Word o PDF para adaptar su formato.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onPrimaryContainer,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: templates.isEmpty
                    ? AppEmptyState(
                        icon: hasActiveFilters
                            ? Icons.search_off_outlined
                            : Icons.view_list_outlined,
                        title: hasActiveFilters
                            ? 'Sin plantillas en este filtro'
                            : 'Plantillas clínicas',
                        description: hasActiveFilters
                            ? 'Prueba otro término o vuelve a ver todas las plantillas.'
                            : 'Duplica una plantilla base para personalizarla con tu formato.',
                        actionLabel: hasActiveFilters ? 'Ver todas' : null,
                        onAction: hasActiveFilters
                            ? () {
                                _searchController.clear();
                                setState(() => _filter = _TemplateFilter.all);
                              }
                            : null,
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.md,
                          AppSpacing.xs,
                          AppSpacing.md,
                          AppSpacing.lg,
                        ),
                        itemCount: templates.length,
                        separatorBuilder: (_, _) =>
                            const SizedBox(height: AppSpacing.sm),
                        itemBuilder: (context, index) => _TemplateCard(
                          template: templates[index],
                          onOpenPreview: () async {
                            await Navigator.of(context).pushNamed<void>(
                              AppRoutes.templatePreview,
                              arguments: TemplatePreviewRouteArgs(
                                templateId: templates[index].id,
                              ),
                            );
                            if (mounted) setState(() {});
                          },
                          onUseForNote: () =>
                              Navigator.of(context).pushNamed<bool>(
                            AppRoutes.smartNotepad,
                            arguments: SmartNotepadRouteArgs(
                              templateId: templates[index].id,
                            ),
                          ),
                          onEdit: () => _openEditTemplate(templates[index]),
                          onDuplicate: () =>
                              _duplicateTemplate(templates[index]),
                          onArchiveOrDelete: () =>
                              _archiveOrDeleteTemplate(templates[index]),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TemplateCard extends StatelessWidget {
  const _TemplateCard({
    required this.template,
    required this.onOpenPreview,
    required this.onUseForNote,
    required this.onEdit,
    required this.onDuplicate,
    required this.onArchiveOrDelete,
  });

  final Template template;
  final VoidCallback onOpenPreview;
  final VoidCallback onUseForNote;
  final VoidCallback onEdit;
  final VoidCallback onDuplicate;
  final VoidCallback onArchiveOrDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final semantic = MedNexoSemanticColors.of(context);
    final active = template.activeVersion;
    final isSeed = template.origin == TemplateOrigin.seed;
    final fieldCount = active?.fields.length ?? 0;
    final sectionCount = active?.sections.length ?? 0;

    final badgeIcon = template.isArchived
        ? Icons.archive_outlined
        : (isSeed ? Icons.verified_outlined : Icons.edit_note_outlined);
    final badgeBg = template.isArchived
        ? semantic.surfaceSubtle
        : (isSeed ? scheme.secondaryContainer : scheme.primaryContainer);
    final badgeFg = template.isArchived
        ? scheme.onSurfaceVariant
        : (isSeed ? scheme.onSecondaryContainer : scheme.onPrimaryContainer);

    return AppSectionCard(
      padding: EdgeInsets.zero,
      onTap: onOpenPreview,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.md,
          AppSpacing.xs,
          AppSpacing.md,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppIconBadge(
              icon: badgeIcon,
              size: 42,
              iconSize: 20,
              backgroundColor: badgeBg,
              foregroundColor: badgeFg,
              borderColor: badgeFg.withValues(alpha: 0.14),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          active?.title ?? template.id,
                          style: theme.textTheme.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.xs + 2,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: badgeBg,
                          borderRadius: AppRadius.pillAll,
                        ),
                        child: Text(
                          template.isArchived
                              ? 'Archivada'
                              : (isSeed ? 'Base' : 'Personalizada'),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: badgeFg,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (active?.description != null &&
                      active!.description!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      active.description!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  const SizedBox(height: AppSpacing.xs + 2),
                  Wrap(
                    spacing: AppSpacing.xs,
                    runSpacing: AppSpacing.xxs,
                    children: [
                      _TemplateMetaPill(
                        text:
                            '$fieldCount ${fieldCount == 1 ? 'campo' : 'campos'}',
                      ),
                      if (sectionCount > 0)
                        _TemplateMetaPill(
                          text:
                              '$sectionCount ${sectionCount == 1 ? 'sección' : 'secciones'}',
                        ),
                    ],
                  ),
                  if (!template.isArchived) ...[
                    const SizedBox(height: AppSpacing.sm),
                    if (isSeed)
                      FilledButton.tonalIcon(
                        key: ValueKey('duplicate_template_${template.id}'),
                        onPressed: onDuplicate,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm + 2,
                          ),
                        ),
                        icon: const Icon(Icons.copy_all_outlined, size: 16),
                        label: const Text('Duplicar y personalizar'),
                      )
                    else
                      FilledButton.icon(
                        key: ValueKey('edit_template_${template.id}'),
                        onPressed: onEdit,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm + 2,
                          ),
                        ),
                        icon: const Icon(Icons.edit_outlined, size: 16),
                        label: const Text('Editar'),
                      ),
                  ],
                ],
              ),
            ),
            PopupMenuButton<String>(
              tooltip: 'Acciones de plantilla',
              onSelected: (value) {
                switch (value) {
                  case 'use':
                    onUseForNote();
                  case 'preview':
                    onOpenPreview();
                  case 'edit':
                    onEdit();
                  case 'duplicate':
                    onDuplicate();
                  case 'archive':
                    onArchiveOrDelete();
                }
              },
              itemBuilder: (_) => [
                if (!template.isArchived)
                  const PopupMenuItem<String>(
                    value: 'use',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.note_add_outlined, size: 19),
                      title: Text('Crear nota con esta plantilla'),
                    ),
                  ),
                const PopupMenuItem<String>(
                  value: 'preview',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.visibility_outlined, size: 19),
                    title: Text('Ver estructura'),
                  ),
                ),
                if (!isSeed && !template.isArchived)
                  const PopupMenuItem<String>(
                    value: 'edit',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.edit_outlined, size: 19),
                      title: Text('Editar'),
                    ),
                  ),
                const PopupMenuItem<String>(
                  value: 'duplicate',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.copy_all_outlined, size: 19),
                    title: Text('Duplicar y personalizar'),
                  ),
                ),
                if (!isSeed && !template.isArchived)
                  const PopupMenuItem<String>(
                    value: 'archive',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.archive_outlined, size: 19),
                      title: Text('Archivar o eliminar'),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _TemplateMetaPill extends StatelessWidget {
  const _TemplateMetaPill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = MedNexoSemanticColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: semantic.surfaceSubtle,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}
