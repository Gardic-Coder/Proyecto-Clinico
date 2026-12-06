import 'package:flutter/material.dart';

import '../../app/router/app_routes.dart';
import '../../app/state/app_scope.dart';
import '../../design_system/design_system.dart';
import '../../platform/storage/clinical_storage.dart';
import '../../templates/models/template_models.dart';
import 'template_editor_helpers.dart';
import 'template_editor_screen.dart';
import 'visual_creator/visual_template_creator_screen.dart';

enum _TemplateFilter { all, seeds, user, archived }

/// Vista principal de gestión de plantillas clínicas (#19).
///
/// Permite buscar, filtrar (oficiales/personalizadas/archivadas), crear nuevas
/// plantillas, duplicar oficiales para personalizarlas, editar plantillas
/// propias (Copy-on-Write), archivar/eliminar y abrir directo una nueva nota.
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

  Future<void> _openVisualCreator() async {
    final created = await Navigator.of(context).push<Template>(
      MaterialPageRoute(
        builder: (_) => const VisualTemplateCreatorScreen(),
      ),
    );
    if (created != null && mounted) {
      setState(() {});
    }
  }

  Future<void> _openCreateTemplate() async {
    final result = await Navigator.of(context).pushNamed<TemplateEditorResult>(
      AppRoutes.templateEditor,
      arguments: const TemplateEditorRouteArgs(),
    );
    if (!mounted) return;
    setState(() {});
    if (result != null) {
      _showSavedSnackBar(result);
    }
  }

  Future<void> _openEditTemplate(Template template) async {
    final result = await Navigator.of(context).pushNamed<TemplateEditorResult>(
      AppRoutes.templateEditor,
      arguments: TemplateEditorRouteArgs(templateId: template.id),
    );
    if (!mounted) return;
    setState(() {});
    if (result != null) {
      _showSavedSnackBar(result);
    }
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

    var hasNotes = false;
    if (noteRepo != null) {
      try {
        final notes = await noteRepo.listNotes(templateId: template.id);
        hasNotes = notes.isNotEmpty;
      } catch (_) {
        hasNotes = true;
      }
    }

    if (!mounted) return;
    final title = template.activeVersion?.title ?? template.id;

    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          hasNotes ? 'Archivar plantilla' : '¿Archivar o eliminar plantilla?',
        ),
        content: Text(
          hasNotes
              ? '«$title» tiene notas asociadas. Se archivará para ocultarla '
                  'al crear nuevas notas sin afectar tus notas históricas.'
              : '«$title» aún no tiene notas asociadas. Puedes archivarla o '
                  'eliminarla definitivamente de este dispositivo.',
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

  void _showSavedSnackBar(TemplateEditorResult result) {
    final msg = result.createdNewVersion
        ? 'Nueva versión de plantilla guardada.'
        : 'Plantilla guardada.';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          action: SnackBarAction(
            label: 'Crear nota',
            onPressed: () {
              Navigator.of(context).pushNamed<String>(
                AppRoutes.noteEditor,
                arguments: NoteEditorRouteArgs(templateId: result.templateId),
              );
            },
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

    final templates = _filteredTemplates();
    final hasArchived = _hasArchivedTemplates();
    final hasActiveFilters =
        _searchController.text.trim().isNotEmpty ||
        _filter != _TemplateFilter.all;
    final showEmptyCta = templates.isEmpty && !hasActiveFilters;

    return Scaffold(
      floatingActionButton: showEmptyCta
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                FloatingActionButton.small(
                  heroTag: 'templates_visual_fab',
                  tooltip: 'Crear desde foto o texto',
                  onPressed: _openVisualCreator,
                  child: const Icon(Icons.document_scanner_outlined),
                ),
                const SizedBox(height: 8),
                FloatingActionButton.extended(
                  key: const ValueKey('new_template_fab'),
                  heroTag: 'templates_fab',
                  onPressed: _openCreateTemplate,
                  icon: const Icon(Icons.add),
                  label: const Text('Nueva plantilla'),
                ),
              ],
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
                    TextField(
                      key: const ValueKey('templates_search_field'),
                      controller: _searchController,
                      onChanged: (_) => setState(() {}),
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: 'Buscar plantillas o campos...',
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
                    const SizedBox(height: AppSpacing.xs),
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
                            label: const Text('Oficiales'),
                            selected: _filter == _TemplateFilter.seeds,
                            onSelected: (_) =>
                                setState(() => _filter = _TemplateFilter.seeds),
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          ChoiceChip(
                            label: const Text('Mis plantillas'),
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
                            ? 'Prueba otro término o crea una nueva plantilla personalizada.'
                            : 'Crea tus propios formatos clínicos o duplica una plantilla oficial.',
                        actionLabel: hasActiveFilters
                            ? 'Ver todas'
                            : 'Nueva plantilla',
                        actionIcon: hasActiveFilters ? null : Icons.add,
                        onAction: hasActiveFilters
                            ? () {
                                _searchController.clear();
                                setState(() => _filter = _TemplateFilter.all);
                              }
                            : _openCreateTemplate,
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.md,
                          AppSpacing.xs,
                          AppSpacing.md,
                          88,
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
                              Navigator.of(context).pushNamed<String>(
                            AppRoutes.noteEditor,
                            arguments: NoteEditorRouteArgs(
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
    final active = template.activeVersion;
    final isSeed = template.origin == TemplateOrigin.seed;
    final fieldCount = active?.fields.length ?? 0;
    final sectionCount = active?.sections.length ?? 0;

    return AppSectionCard(
      padding: EdgeInsets.zero,
      child: InkWell(
        onTap: onOpenPreview,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.sm,
            AppSpacing.xs,
            AppSpacing.sm,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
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
                            template.isArchived
                                ? 'Archivada'
                                : (isSeed ? 'Oficial' : 'Propia'),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: isSeed
                                  ? scheme.onSecondaryContainer
                                  : scheme.onPrimaryContainer,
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
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      [
                        'v${template.currentVersion}',
                        '$fieldCount ${fieldCount == 1 ? 'campo' : 'campos'}',
                        if (sectionCount > 0)
                          '$sectionCount ${sectionCount == 1 ? 'sección' : 'secciones'}',
                      ].join(' · '),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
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
                      child: Text('Crear nota con esta plantilla'),
                    ),
                  const PopupMenuItem<String>(
                    value: 'preview',
                    child: Text('Ver estructura'),
                  ),
                  if (!isSeed && !template.isArchived)
                    const PopupMenuItem<String>(
                      value: 'edit',
                      child: Text('Editar plantilla'),
                    ),
                  const PopupMenuItem<String>(
                    value: 'duplicate',
                    child: Text('Duplicar y personalizar'),
                  ),
                  if (!isSeed && !template.isArchived)
                    const PopupMenuItem<String>(
                      value: 'archive',
                      child: Text('Archivar o eliminar'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
