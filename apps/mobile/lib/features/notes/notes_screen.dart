import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/router/app_routes.dart';
import '../../app/state/app_scope.dart';
import '../../config.dart';
import '../../design_system/design_system.dart';
import '../../storage/local_storage_controller.dart';
import '../../storage/repositories/drift_note_repository.dart';
import '../../templates/models/note_models.dart';
import '../../templates/models/template_models.dart';
import '../capture/capture_mode.dart';
import 'note_detail_screen.dart';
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
  });

  final bool enableAiCapture;

  @override
  State<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends State<NotesScreen> {
  final _searchController = TextEditingController();
  Timer? _searchDebounce;

  LocalStorageController? _attachedStorage;
  bool _loading = false;
  String? _error;
  List<Note> _notes = const [];
  NoteStatus? _statusFilter;
  NoteSortOrder _sortOrder = NoteSortOrder.updatedDesc;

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
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _attachedStorage?.removeListener(_onStorageChanged);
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
        if (_statusFilter != null) {
          results = results
              .where((n) => n.status == _statusFilter)
              .toList(growable: false);
        }
      } else {
        results = await repo.listNotes(
          status: _statusFilter,
          sortOrder: _sortOrder,
        );
      }
      if (!mounted) return;
      setState(() {
        _notes = results;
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

  Future<void> _createNote() async {
    final registry = _attachedStorage?.templateRegistry;
    final available = registry?.all() ?? const <Template>[];
    if (available.isEmpty) return;

    String? chosenTemplateId;
    if (available.length == 1) {
      chosenTemplateId = available.first.id;
    } else {
      chosenTemplateId = await showModalBottomSheet<String>(
        context: context,
        builder: (sheetContext) {
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    AppSpacing.xs,
                    AppSpacing.md,
                    AppSpacing.xs,
                  ),
                  child: Text(
                    'Elige una plantilla',
                    style: Theme.of(sheetContext).textTheme.titleMedium,
                  ),
                ),
                for (final tpl in available)
                  ListTile(
                    leading: const Icon(Icons.view_list_outlined),
                    title: Text(tpl.activeVersion?.title ?? tpl.id),
                    subtitle: tpl.activeVersion?.description != null
                        ? Text(
                            tpl.activeVersion!.description!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          )
                        : null,
                    onTap: () => Navigator.of(sheetContext).pop(tpl.id),
                  ),
              ],
            ),
          );
        },
      );
    }

    if (chosenTemplateId == null || !mounted) return;
    final savedId = await Navigator.of(context).pushNamed<String>(
      AppRoutes.noteEditor,
      arguments: NoteEditorRouteArgs(templateId: chosenTemplateId),
    );
    if (savedId != null && mounted) {
      await _reloadNotes();
    }
  }

  Future<void> _openDetail(Note note) async {
    final result = await Navigator.of(context).pushNamed<NoteDetailResult>(
      AppRoutes.noteDetail,
      arguments: NoteDetailRouteArgs(noteId: note.id),
    );
    if (!mounted) return;
    if (result?.deletedNoteId != null) {
      final deletedId = result!.deletedNoteId!;
      await _reloadNotes();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: const Text('Nota eliminada.'),
            action: SnackBarAction(
              label: 'Deshacer',
              onPressed: () async {
                final repo = _attachedStorage?.noteRepository;
                if (repo == null) return;
                await repo.restoreNote(deletedId);
                await _reloadNotes();
              },
            ),
          ),
        );
    } else if (result?.mutated == true) {
      await _reloadNotes();
    }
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

    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('new_note_fab'),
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
                  children: [
                    TextField(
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
                    const SizedBox(height: AppSpacing.xs),
                    Row(
                      children: [
                        Expanded(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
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
                                  selected:
                                      _statusFilter == NoteStatus.finalized,
                                  onSelected: (_) {
                                    setState(
                                      () =>
                                          _statusFilter = NoteStatus.finalized,
                                    );
                                    _reloadNotes();
                                  },
                                ),
                              ],
                            ),
                          ),
                        ),
                        PopupMenuButton<NoteSortOrder>(
                          tooltip: 'Ordenar',
                          initialValue: _sortOrder,
                          onSelected: (next) {
                            setState(() => _sortOrder = next);
                            _reloadNotes();
                          },
                          itemBuilder: (_) => [
                            for (final order in NoteSortOrder.values)
                              PopupMenuItem<NoteSortOrder>(
                                value: order,
                                child: Text(_sortLabel(order)),
                              ),
                          ],
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.xs,
                              vertical: AppSpacing.xxs,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.sort, size: 18),
                                const SizedBox(width: AppSpacing.xxs),
                                Text(
                                  _sortLabel(_sortOrder),
                                  style: Theme.of(context).textTheme.labelSmall,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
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
        return AppSectionCard(
          padding: EdgeInsets.zero,
          child: InkWell(
            onTap: () => _openDetail(note),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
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
                      style: theme.textTheme.bodySmall,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  const SizedBox(height: AppSpacing.xs),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _templateTitle(note.templateId),
                          style: theme.textTheme.labelSmall,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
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
            ),
          ),
        );
      },
    );
  }
}
