import 'package:flutter/material.dart';

import '../../app/router/app_routes.dart';
import '../../app/state/app_scope.dart';
import '../../design_system/design_system.dart';
import '../../templates/models/field_definition.dart';
import '../../templates/models/note_models.dart';
import '../../templates/models/template_models.dart';
import 'note_draft_conflict_dialog.dart';
import 'note_field_widgets.dart';

/// Resultado devuelto al listado cuando se cierra [NoteDetailScreen].
class NoteDetailResult {
  const NoteDetailResult({
    this.deletedNoteId,
    this.mutated = false,
  });

  final String? deletedNoteId;
  final bool mutated;
}

/// Pantalla de lectura detallada de una nota clínica local cifrada.
class NoteDetailScreen extends StatefulWidget {
  const NoteDetailScreen({
    super.key,
    required this.noteId,
  });

  final String noteId;

  @override
  State<NoteDetailScreen> createState() => _NoteDetailScreenState();
}

class _NoteDetailScreenState extends State<NoteDetailScreen> {
  bool _loading = true;
  bool _initialized = false;
  bool _mutated = false;
  String? _error;

  Note? _note;
  TemplateVersion? _templateVersion;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      _load();
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final storage = StorageScope.maybeOf(context);
    final noteRepo = storage?.noteRepository;
    final templateRegistry = storage?.templateRegistry;

    if (noteRepo == null) {
      setState(() {
        _error = 'El almacenamiento local cifrado no está disponible.';
        _loading = false;
      });
      return;
    }

    try {
      final note = await noteRepo.getNoteById(widget.noteId);
      if (note == null) {
        if (!mounted) return;
        setState(() {
          _error = 'Esta nota ya no existe o fue eliminada.';
          _loading = false;
        });
        return;
      }

      final version = await storage?.getTemplateVersion(
            note.templateId,
            note.templateVersion,
          ) ??
          templateRegistry?.byId(note.templateId)?.activeVersion;

      if (!mounted) return;
      setState(() {
        _note = note;
        _templateVersion = version;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo cargar la nota: $e';
        _loading = false;
      });
    }
  }

  Future<void> _openNotebook() async {
    await Navigator.of(context).pushNamed<bool>(
      AppRoutes.notebook,
      arguments: NotebookRouteArgs(noteId: widget.noteId),
    );
    if (!mounted) return;
    _mutated = true;
    await _load();
  }

  Future<void> _openEditor() async {
    final note = _note;
    if (note == null) return;
    final storage = StorageScope.maybeOf(context);
    var resumePending = false;
    if (storage != null) {
      final resolution = await resolvePendingDraftConflict(
        context,
        storage: storage,
        targetNoteId: note.id,
      );
      if (!mounted || resolution == PendingDraftResolution.cancelled) return;
      resumePending = resolution == PendingDraftResolution.resumePending;
    }

    final savedId = await Navigator.of(context).pushNamed<String>(
      AppRoutes.noteEditor,
      arguments: resumePending
          ? const NoteEditorRouteArgs(resumeAutosaveDraft: true)
          : NoteEditorRouteArgs(noteId: note.id),
    );
    if (savedId != null && mounted) {
      _mutated = true;
      await _load();
    }
  }

  Future<void> _toggleStatus() async {
    final note = _note;
    final noteRepo = StorageScope.maybeOf(context)?.noteRepository;
    if (note == null || noteRepo == null) return;

    final nextStatus = note.status == NoteStatus.finalized
        ? NoteStatus.draft
        : NoteStatus.finalized;
    final updated = note.copyWith(
      status: nextStatus,
      updatedAt: DateTime.now().toUtc(),
    );
    await noteRepo.saveNote(updated);
    if (!mounted) return;
    _mutated = true;
    await _load();
  }

  Future<void> _confirmAndDelete() async {
    final note = _note;
    final noteRepo = StorageScope.maybeOf(context)?.noteRepository;
    if (note == null || noteRepo == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final scheme = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: const Text('¿Eliminar nota clínica?'),
          content: Text(
            'Se eliminará «${note.title}» del listado y de la búsqueda local.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Eliminar'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;
    await noteRepo.softDeleteNote(note.id);
    if (!mounted) return;
    Navigator.of(context).pop(
      NoteDetailResult(deletedNoteId: note.id, mutated: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    final note = _note;
    return PopScope<NoteDetailResult>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          Navigator.of(context).pop(NoteDetailResult(mutated: _mutated));
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Detalle de nota'),
          actions: [
            if (note != null) ...[
              IconButton(
                tooltip: 'Abrir libreta',
                onPressed: _openNotebook,
                icon: const Icon(Icons.auto_stories_outlined),
              ),
              IconButton(
                tooltip: 'Editar',
                onPressed: _openEditor,
                icon: const Icon(Icons.edit_outlined),
              ),
              IconButton(
                tooltip: 'Eliminar',
                onPressed: _confirmAndDelete,
                icon: Icon(
                  Icons.delete_outline,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ],
          ],
        ),
        body: _buildBody(context),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) {
      return const AppLoadingState(
        useSkeleton: true,
        skeletonItemCount: 3,
      );
    }

    if (_error != null || _note == null) {
      return AppErrorState(
        title: 'No se pudo mostrar la nota',
        message: _error ?? 'Nota no encontrada.',
        onRetry: _load,
      );
    }

    final note = _note!;
    final version = _templateVersion;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final semantic = MedNexoSemanticColors.of(context);
    final isFinalized = note.status == NoteStatus.finalized;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: AppSpacing.contentMaxWidth,
        ),
        child: ListView(
          padding: AppSpacing.screenPadding,
          children: [
            AppSectionCard(
              padding: const EdgeInsets.all(AppSpacing.md),
              accentColor: isFinalized
                  ? semantic.success
                  : scheme.primary.withValues(alpha: 0.45),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          note.title,
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs),
                      NoteStatusBadge(status: note.status),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.xs,
                    runSpacing: AppSpacing.xxs,
                    children: [
                      Container(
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
                              Icons.view_list_outlined,
                              size: 13,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${version?.title ?? note.templateId} · v${note.templateVersion}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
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
                              Icons.schedule,
                              size: 13,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Actualizada: ${formatClinicalTimestamp(note.updatedAt)}',
                              style: AppTypography.tabular(
                                theme.textTheme.labelSmall!,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Wrap(
                    spacing: AppSpacing.xs,
                    runSpacing: AppSpacing.xs,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: _openEditor,
                        icon: const Icon(Icons.edit_outlined, size: 16),
                        label: const Text('Editar'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _toggleStatus,
                        icon: Icon(
                          note.status == NoteStatus.finalized
                              ? Icons.edit_note_outlined
                              : Icons.task_alt_outlined,
                          size: 16,
                        ),
                        label: Text(
                          note.status == NoteStatus.finalized
                              ? 'Pasar a borrador'
                              : 'Marcar finalizada',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (version != null) ...[
              if (version.fieldsForSection(null).isNotEmpty) ...[
                const SizedBox(height: AppSpacing.sectionGap),
                _buildReadSection(
                  context,
                  fields: version.fieldsForSection(null),
                  note: note,
                ),
              ],
              for (final section in version.orderedSections) ...[
                const SizedBox(height: AppSpacing.sectionGap),
                AppSectionHeader(title: section.title),
                _buildReadSection(
                  context,
                  fields: version.fieldsForSection(section.key),
                  note: note,
                ),
              ],
            ] else if (note.values.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sectionGap),
              AppSectionCard(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < note.values.length; i++) ...[
                      if (i > 0) const Divider(height: AppSpacing.lg),
                      Text(
                        note.values[i].fieldKey,
                        style: theme.textTheme.labelMedium,
                      ),
                      const SizedBox(height: AppSpacing.xxs),
                      Text(
                        formatNoteFieldValue(null, note.values[i].value),
                        style: theme.textTheme.bodyMedium,
                      ),
                    ],
                  ],
                ),
              ),
            ] else ...[
              const SizedBox(height: AppSpacing.sectionGap),
              AppSectionCard(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Text(
                  'Esta nota aún no tiene campos registrados.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.xl),
          ],
        ),
      ),
    );
  }

  Widget _buildReadSection(
    BuildContext context, {
    required List<FieldDefinition> fields,
    required Note note,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (fields.isEmpty) return const SizedBox.shrink();

    return AppSectionCard(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < fields.length; i++) ...[
            if (i > 0) const Divider(height: AppSpacing.lg),
            Text(
              fields[i].label,
              style: theme.textTheme.labelMedium,
            ),
            const SizedBox(height: AppSpacing.xxs),
            Builder(
              builder: (_) {
                final formatted = formatNoteFieldValue(
                  fields[i],
                  note.valueByKey(fields[i].key)?.value,
                );
                if (formatted.isEmpty) {
                  return Text(
                    'Sin registrar',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontStyle: FontStyle.italic,
                    ),
                  );
                }
                return Text(
                  formatted,
                  style: theme.textTheme.bodyMedium,
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}
