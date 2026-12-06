import 'dart:async';

import 'package:flutter/material.dart';

import '../../ai/field_mapping.dart';
import '../../app/state/app_scope.dart';
import '../../design_system/design_system.dart';
import '../../platform/storage/clinical_storage.dart';
import '../../patients/models/patient.dart';
import '../../storage/uuid_v7.dart';
import '../../templates/models/note_fragment.dart';
import '../../templates/models/note_models.dart';
import '../../templates/models/template_models.dart';
import '../../templates/registry/template_registry.dart';
import 'notebook_controller.dart';
import 'notebook_style.dart';

/// Libreta inteligente con fragmentos coloreados, etiquetas y reasignación.
///
/// Acepta texto libre (pegado, escrito o dictado por el teclado del sistema),
/// lo divide en fragmentos y ejecuta el mapeo heurístico on-device. El usuario
/// puede reasignar cada fragmento tocándolo. El temporizador de autosave
/// persiste en la copia cifrada única y se restaura al volver a abrir.
class NotebookScreen extends StatefulWidget {
  const NotebookScreen({
    super.key,
    this.noteId,
    this.templateId,
    this.patientId,
    this.autosaveDebounce = const Duration(milliseconds: 1200),
  });

  final String? noteId;
  final String? templateId;
  final String? patientId;
  final Duration autosaveDebounce;

  @override
  State<NotebookScreen> createState() => _NotebookScreenState();
}

class _NotebookScreenState extends State<NotebookScreen> {
  final _titleController = TextEditingController();
  final _pasteController = TextEditingController();
  Timer? _autosaveTimer;

  NotebookController? _controller;
  NoteRepository? _noteRepository;
  NoteDraftStore? _draftStore;
  Map<String, FieldStyle> _styles = const {};
  String _patientId = kPlaceholderPatientId;
  String? _encounterId;
  NoteStatus _status = NoteStatus.draft;
  String? _error;
  bool _loading = true;
  bool _saving = false;
  bool _restoredDraft = false;
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    _titleController.addListener(_onTitleChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _autosaveTimer?.cancel();
    _titleController.removeListener(_onTitleChanged);
    _titleController.dispose();
    _pasteController.dispose();
    final controller = _controller;
    if (controller != null && _dirty) {
      unawaited(_saveDraft());
    }
    controller?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final storage = StorageScope.maybeOf(context);
    final registry = storage?.templateRegistry;
    final noteRepository = storage?.noteRepository;
    if (storage == null ||
        !storage.isReady ||
        registry == null ||
        noteRepository == null) {
      if (!mounted) return;
      setState(() {
        _error = 'El almacenamiento local cifrado no está disponible.';
        _loading = false;
      });
      return;
    }

    try {
      Note? note;
      TemplateVersion? version;
      var fragments = <NoteFragment>[];

      if (widget.noteId != null) {
        final bundle = await noteRepository.getNoteWithFragments(widget.noteId!);
        if (bundle == null) {
          throw StateError('La nota ya no existe.');
        }
        note = bundle.note;
        fragments = bundle.fragments;
        version = await storage.getTemplateVersion(
              note.templateId,
              note.templateVersion,
            ) ??
            registry.byId(note.templateId)?.activeVersion;
      } else {
        version = _resolveNewTemplate(registry);
        if (version != null) {
          final now = DateTime.now().toUtc();
          note = Note(
            id: UuidV7.generate(),
            patientId: widget.patientId ?? kPlaceholderPatientId,
            templateId: version.templateId,
            templateVersion: version.version,
            contractVersion: kNoteContractVersion,
            title: 'Libreta — ${DateTime.now().toIso8601String().split('T').first}',
            status: NoteStatus.draft,
            values: const [],
            createdAt: now,
            updatedAt: now,
          );
        }
      }

      if (version == null || note == null) {
        throw StateError('No se encontró una plantilla válida.');
      }
      final resolvedVersion = version;
      final resolvedNote = note;

      final draftStore = storage.noteDraftStore;
      final draft = await draftStore?.loadDraft();
      if (draft != null && await _canRestoreDraft(draft, resolvedNote, noteRepository)) {
        note = resolvedNote.copyWith(
          title: draft.title,
          patientId: draft.patientId,
          status: draft.status,
          values: draft.values,
        );
        fragments = draft.fragments ?? fragments;
        // Un draft nuevo no tiene nota persistida: al reabrir se genera otro id.
        fragments = [
          for (final fragment in fragments)
            fragment.noteId == note.id
                ? fragment
                : fragment.copyWith(noteId: note.id),
        ];
        _restoredDraft = true;
      } else {
        note = resolvedNote;
      }

      _noteRepository = noteRepository;
      _draftStore = draftStore;
      _patientId = note.patientId;
      _encounterId = note.encounterId;
      _status = note.status;
      _titleController.text = note.title;

      final controller = NotebookController(
        note: note,
        template: resolvedVersion,
        fragments: fragments,
      );
      controller.addListener(_onControllerChanged);

      if (!mounted) return;
      setState(() {
        _controller = controller;
        _styles = buildFieldStyles(
          resolvedVersion,
          Theme.of(context).colorScheme,
        );
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'No se pudo abrir la libreta: $e';
        _loading = false;
      });
    }
  }

  TemplateVersion? _resolveNewTemplate(TemplateRegistry registry) {
    final wanted = widget.templateId;
    if (wanted != null && wanted.isNotEmpty) {
      final template = registry.byId(wanted);
      if (template != null) return template.activeVersion;
    }
    final all = registry.all();
    return all.isEmpty ? null : all.first.activeVersion;
  }

  Future<bool> _canRestoreDraft(
    NoteAutosaveDraft draft,
    Note note,
    NoteRepository repository,
  ) async {
    if (draft.fragments == null || draft.fragments!.isEmpty) return false;
    if (draft.templateId != note.templateId ||
        draft.templateVersion != note.templateVersion) {
      return false;
    }
    if (widget.noteId != null) {
      return draft.sourceNoteId == widget.noteId;
    }
    final sourceId = draft.sourceNoteId;
    if (sourceId == null) return true;
    return await repository.getNoteById(sourceId) == null;
  }

  void _onTitleChanged() {
    _dirty = true;
    _scheduleDraft();
  }

  void _onControllerChanged() {
    _dirty = true;
    _scheduleDraft();
    if (mounted) setState(() {});
  }

  void _scheduleDraft() {
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(widget.autosaveDebounce, _saveDraft);
  }

  Future<void> _saveDraft() async {
    final controller = _controller;
    final store = _draftStore;
    if (controller == null || store == null) return;
    try {
      await store.saveDraft(
        controller.buildDraft(
          title: _titleController.text,
          patientId: _patientId,
          encounterId: _encounterId,
          status: _status,
          includeSourceNoteId: widget.noteId != null,
        ),
      );
    } catch (_) {
      // Mejor esfuerzo: no se interrumpe la edición por un fallo de autosave.
    }
  }

  Future<void> _analyzePastedText() async {
    final text = _pasteController.text.trim();
    if (text.isEmpty) {
      _showMessage('Pega o escribe primero el texto libre.');
      return;
    }
    await _controller?.importText(text);
    _pasteController.clear();
  }

  Future<void> _save() async {
    final controller = _controller;
    final repository = _noteRepository;
    if (controller == null || repository == null || _saving) return;
    _autosaveTimer?.cancel();
    setState(() => _saving = true);
    try {
      await controller.save(
        repository: repository,
        draftStore: _draftStore,
        title: _titleController.text,
        patientId: _patientId,
        encounterId: _encounterId,
        status: _status,
      );
      _autosaveTimer?.cancel();
      _dirty = false;
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _showMessage('No se pudo guardar la libreta: $e');
    }
  }

  Future<void> _reassign(NoteFragment fragment) async {
    final controller = _controller;
    if (controller == null) return;
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => _FieldPickerSheet(
        styles: _styles,
        currentField: fragment.fieldKey,
        suggestedField: controller.suggestedFieldFor(fragment.id),
      ),
    );
    if (selected == null || !mounted) return;
    controller.reassign(
      fragment.id,
      selected == _FieldPickerSheet.unassigned ? null : selected,
    );
  }

  Future<void> _showDocument() async {
    final controller = _controller;
    if (controller == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final note = controller.note;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.85,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Documento', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text(
                    _titleController.text,
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final style in _styles.values)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      style.icon,
                                      size: 16,
                                      color: style.color,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      style.label,
                                      style: theme.textTheme.labelLarge,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _formatValue(note.valueByKey(style.key)?.value),
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  String _formatValue(Object? value) {
    if (value == null) return '—';
    if (value is List) return value.join(', ');
    return '$value';
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (_loading) {
      return const Scaffold(body: AppLoadingState(useSkeleton: true));
    }
    if (_error != null || controller == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Libreta inteligente')),
        body: AppErrorState(
          title: 'No se pudo abrir la libreta',
          message: _error ?? 'Error desconocido.',
          onRetry: () {
            setState(() => _loading = true);
            _load();
          },
        ),
      );
    }

    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(
            title: const Text('Libreta inteligente'),
            actions: [
              IconButton(
                tooltip: 'Documento',
                onPressed: _showDocument,
                icon: const Icon(Icons.description_outlined),
              ),
              IconButton(
                tooltip: 'Deshacer',
                onPressed: controller.canUndo ? controller.undo : null,
                icon: const Icon(Icons.undo),
              ),
              IconButton(
                tooltip: 'Rehacer',
                onPressed: controller.canRedo ? controller.redo : null,
                icon: const Icon(Icons.redo),
              ),
              TextButton.icon(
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
                  if (_restoredDraft)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.md,
                        AppSpacing.xs,
                        AppSpacing.md,
                        0,
                      ),
                      child: AppInlineBanner(
                        tone: AppBannerTone.info,
                        icon: Icons.restore,
                        message: 'Se restauró la libreta pendiente de guardar.',
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.md,
                      AppSpacing.xs,
                      AppSpacing.md,
                      0,
                    ),
                    child: TextField(
                      key: const ValueKey('notebook_title_field'),
                      controller: _titleController,
                      decoration: const InputDecoration(
                        labelText: 'Título de la nota',
                      ),
                    ),
                  ),
                  _Legend(styles: _styles.values.toList(growable: false)),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.md,
                      AppSpacing.xs,
                      AppSpacing.md,
                      AppSpacing.xs,
                    ),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpacing.sm),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextField(
                              key: const ValueKey('notebook_paste_field'),
                              controller: _pasteController,
                              minLines: 3,
                              maxLines: 7,
                              decoration: const InputDecoration(
                                hintText:
                                    'Pega, escribe o dicta el texto libre. '
                                    'Cada línea o párrafo se convertirá en un '
                                    'fragmento asignable.',
                                border: OutlineInputBorder(),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    controller.lastMap == null
                                        ? 'Mapeo heurístico local, sin red.'
                                        : '${controller.assignedCount} asignados · '
                                            '${controller.reviewCount} por revisar · '
                                            '${controller.lastMap!.latencyMs.toStringAsFixed(1)} ms',
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ),
                                FilledButton.icon(
                                  key: const ValueKey('notebook_analyze_button'),
                                  onPressed:
                                      controller.busy ? null : _analyzePastedText,
                                  icon: const Icon(Icons.auto_awesome_outlined),
                                  label: const Text('Analizar'),
                                ),
                              ],
                            ),
                            if (controller.busy) ...[
                              const SizedBox(height: 8),
                              const LinearProgressIndicator(),
                            ],
                            if (controller.error != null) ...[
                              const SizedBox(height: 8),
                              AppInlineBanner(
                                tone: AppBannerTone.error,
                                message: controller.error!,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: controller.fragments.isEmpty
                        ? const AppEmptyState(
                            icon: Icons.auto_stories_outlined,
                            title: 'Libreta vacía',
                            description:
                                'Pega el texto de una historia o dictado. '
                                'La app lo dividirá en fragmentos y sugerirá '
                                'un campo para cada uno.',
                          )
                        : ListView.builder(
                            key: const ValueKey('notebook_fragments_list'),
                            padding: const EdgeInsets.fromLTRB(
                              AppSpacing.md,
                              0,
                              AppSpacing.md,
                              AppSpacing.xl,
                            ),
                            itemCount: controller.fragments.length,
                            itemBuilder: (context, index) {
                              final fragment = controller.fragments[index];
                              final style =
                                  _styles[fragment.fieldKey ?? ''];
                              final suggestion = controller.suggestionFor(
                                fragment.id,
                              );
                              return RepaintBoundary(
                                child: _FragmentTile(
                                  fragment: fragment,
                                  style: style,
                                  suggestedStyle:
                                      _styles[suggestion?.fieldKey ?? ''],
                                  confidence:
                                      controller.confidenceFor(fragment),
                                  needsReview:
                                      controller.fragmentNeedsReview(fragment),
                                  isManual: controller.isManual(fragment.id),
                                  onTap: () => _reassign(fragment),
                                ),
                              );
                            },
                          ),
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

class _Legend extends StatelessWidget {
  const _Legend({required this.styles});

  final List<FieldStyle> styles;

  @override
  Widget build(BuildContext context) {
    if (styles.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 42,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        itemCount: styles.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, index) {
          final style = styles[index];
          return Center(
            child: Chip(
              visualDensity: VisualDensity.compact,
              avatar: Icon(style.icon, size: 15, color: style.color),
              label: Text(style.label),
              side: BorderSide(color: style.color.withValues(alpha: 0.45)),
            ),
          );
        },
      ),
    );
  }
}

class _FragmentTile extends StatelessWidget {
  const _FragmentTile({
    required this.fragment,
    required this.style,
    required this.suggestedStyle,
    required this.confidence,
    required this.needsReview,
    required this.isManual,
    required this.onTap,
  });

  final NoteFragment fragment;
  final FieldStyle? style;
  final FieldStyle? suggestedStyle;
  final double confidence;
  final bool needsReview;
  final bool isManual;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = style?.color ?? theme.colorScheme.outline;
    final confidenceLabel = confidence <= 0
        ? 'Sin asignar'
        : confidence >= FieldMapSuggestion.reviewThreshold
            ? 'Confianza ${(confidence * 100).round()}%'
            : 'Revisar ${(confidence * 100).round()}%';
    final semanticField = style?.label ?? 'sin asignar';
    return Semantics(
      button: true,
      label: 'Fragmento asignado a $semanticField. '
          '$confidenceLabel. ${fragment.text}',
      child: Card(
        margin: const EdgeInsets.only(bottom: AppSpacing.sm),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: accent, width: 6),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.sm),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _FieldBadge(style: style),
                            _ConfidenceBadge(
                              label: confidenceLabel,
                              color: needsReview
                                  ? theme.colorScheme.error
                                  : theme.colorScheme.primary,
                              icon: isManual
                                  ? Icons.edit_outlined
                                  : needsReview
                                      ? Icons.rate_review_outlined
                                      : Icons.verified_outlined,
                            ),
                            if (suggestedStyle != null &&
                                suggestedStyle!.key != fragment.fieldKey)
                              Text(
                                'Sugerido: ${suggestedStyle!.label}',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          fragment.text,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Icon(
                      Icons.chevron_right,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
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

class _FieldBadge extends StatelessWidget {
  const _FieldBadge({required this.style});

  final FieldStyle? style;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (style == null) {
      return Chip(
        visualDensity: VisualDensity.compact,
        avatar: const Icon(Icons.help_outline, size: 14),
        label: const Text('Sin asignar'),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: style!.color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: style!.color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(style!.icon, size: 14, color: style!.color),
          const SizedBox(width: 4),
          Text(
            style!.label,
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _ConfidenceBadge extends StatelessWidget {
  const _ConfidenceBadge({
    required this.label,
    required this.color,
    required this.icon,
  });

  final String label;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 3),
          Text(
            label,
            style: Theme.of(context)
                .textTheme
                .labelSmall
                ?.copyWith(color: color, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _FieldPickerSheet extends StatelessWidget {
  const _FieldPickerSheet({
    required this.styles,
    required this.currentField,
    required this.suggestedField,
  });

  static const String unassigned = '__unassigned__';

  final Map<String, FieldStyle> styles;
  final String? currentField;
  final String? suggestedField;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          const ListTile(
            title: Text('Asignar fragmento a un campo'),
            subtitle: Text(
              'El documento se actualiza al instante. Usa la etiqueta y el '
              'icono, no solo el color.',
            ),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.block_outlined),
            title: const Text('Sin asignar'),
            trailing: currentField == null
                ? const Icon(Icons.check)
                : null,
            onTap: () => Navigator.of(context).pop(unassigned),
          ),
          for (final style in styles.values)
            ListTile(
              leading: Icon(style.icon, color: style.color),
              title: Text(style.label),
              subtitle: style.key == suggestedField
                  ? const Text('Sugerido por el mapeo')
                  : null,
              trailing: currentField == style.key
                  ? const Icon(Icons.check)
                  : null,
              onTap: () => Navigator.of(context).pop(style.key),
            ),
        ],
      ),
    );
  }
}
