import 'package:flutter/material.dart';

import '../../app/router/app_routes.dart';
import '../../app/state/app_scope.dart';
import '../../design_system/design_system.dart';
import '../../platform/storage/clinical_storage.dart';
import '../../patients/models/encounter.dart';
import '../../patients/models/patient.dart';
import '../../templates/models/note_models.dart';
import '../../templates/models/template_models.dart';
import '../notes/note_detail_screen.dart';
import '../notes/note_field_widgets.dart';

/// Timeline local de un paciente: encuentros, notas y acceso a nueva nota.
///
/// Todos los datos se leen de la BD cifrada del dispositivo; las notas se
/// vuelven a filtrar por `patientId` como defensa en profundidad.
class PatientTimelineScreen extends StatefulWidget {
  const PatientTimelineScreen({
    super.key,
    required this.patientId,
  });

  final String patientId;

  @override
  State<PatientTimelineScreen> createState() => _PatientTimelineScreenState();
}

class _PatientTimelineScreenState extends State<PatientTimelineScreen> {
  bool _loading = true;
  String? _error;
  Patient? _patient;
  List<Encounter> _encounters = const [];
  List<Note> _notes = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loading && _patient == null && _error == null) {
      _load();
    }
  }

  Future<void> _load() async {
    final storage = StorageScope.maybeOf(context);
    final patientRepo = storage?.patientRepository;
    final noteRepo = storage?.noteRepository;
    final encounterRepo = storage?.encounterRepository;
    if (storage == null ||
        !storage.isReady ||
        patientRepo == null ||
        noteRepo == null) {
      setState(() {
        _loading = false;
        _error = 'El almacenamiento local cifrado no está disponible.';
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final patient = await patientRepo.getPatientById(widget.patientId);
      final encounters = encounterRepo == null
          ? const <Encounter>[]
          : await encounterRepo.listEncountersByPatient(widget.patientId);
      final notes = await noteRepo.listNotes(
        patientId: widget.patientId,
        sortOrder: NoteSortOrder.updatedDesc,
      );
      if (!mounted) return;
      setState(() {
        _patient = patient;
        _encounters = encounters;
        // Defensa en profundidad: nunca mostrar notas de otro paciente.
        _notes = notes
            .where((note) => note.patientId == widget.patientId)
            .toList(growable: false);
        _loading = false;
        if (patient == null) {
          _error = 'El paciente ya no existe o fue eliminado.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'No se pudo cargar la historia local: $e';
      });
    }
  }

  Future<void> _openNote(Note note) async {
    final result = await Navigator.of(context).pushNamed<NoteDetailResult>(
      AppRoutes.noteDetail,
      arguments: NoteDetailRouteArgs(noteId: note.id),
    );
    if (result != null && mounted) {
      await _load();
    }
  }

  Future<void> _createNote() async {
    final registry = StorageScope.maybeOf(context)?.templateRegistry;
    final templates = registry?.all() ?? const <Template>[];
    if (templates.isEmpty) return;

    final chosen = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
              title: Text('Elige una plantilla para la nueva nota'),
            ),
            for (final template in templates)
              ListTile(
                leading: const Icon(Icons.view_list_outlined),
                title: Text(template.activeVersion?.title ?? template.id),
                subtitle: template.activeVersion?.description == null
                    ? null
                    : Text(
                        template.activeVersion!.description!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                onTap: () =>
                    Navigator.of(sheetContext).pop(template.id),
              ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;

    await Navigator.of(context).pushNamed<String>(
      AppRoutes.noteEditor,
      arguments: NoteEditorRouteArgs(
        templateId: chosen,
        patientId: widget.patientId,
      ),
    );
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final patient = _patient;

    return Scaffold(
      appBar: AppBar(
        title: Text(patient?.displayName ?? 'Historia del paciente'),
        actions: [
          IconButton(
            tooltip: 'Actualizar',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null && patient == null
              ? AppEmptyState(
                  icon: Icons.person_off_outlined,
                  title: 'Paciente no disponible',
                  description: _error!,
                )
              : ListView(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  children: [
                    if (patient != null) _PatientCard(patient: patient),
                    const SizedBox(height: AppSpacing.sm),
                    FilledButton.icon(
                      key: const ValueKey('timeline_new_note'),
                      onPressed: _createNote,
                      icon: const Icon(Icons.add),
                      label: const Text('Nueva nota para este paciente'),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    if (_error != null)
                      AppInlineBanner(
                        tone: AppBannerTone.error,
                        message: _error!,
                      ),
                    Text('Línea de tiempo',
                        style: theme.textTheme.titleMedium),
                    const SizedBox(height: AppSpacing.xs),
                    if (_encounters.isEmpty && _notes.isEmpty)
                      const AppEmptyState(
                        icon: Icons.history_outlined,
                        title: 'Sin actividad todavía',
                        description:
                            'Crea la primera nota para este paciente para '
                            'empezar su historia local.',
                      )
                    else ...[
                      for (final encounter in _encounters)
                        _EncounterCard(
                          encounter: encounter,
                          notes: _notes
                              .where((n) => n.encounterId == encounter.id)
                              .toList(growable: false),
                          onOpenNote: _openNote,
                        ),
                      if (_notes.any((n) => n.encounterId == null)) ...[
                        if (_encounters.isNotEmpty)
                          const Padding(
                            padding: EdgeInsets.symmetric(
                              vertical: AppSpacing.xs,
                            ),
                            child: Divider(),
                          ),
                        Text(
                          'Notas sin episodio',
                          style: theme.textTheme.titleSmall,
                        ),
                        for (final note in _notes)
                          if (note.encounterId == null)
                            _NoteTile(note: note, onTap: _openNote),
                      ],
                    ],
                  ],
                ),
    );
  }
}

class _PatientCard extends StatelessWidget {
  const _PatientCard({required this.patient});

  final Patient patient;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final details = [
      if (patient.documentNumber != null)
        '${patient.documentType?.wireName ?? 'Doc'}: ${patient.documentNumber}',
      if (patient.birthDate != null) 'Nacimiento: ${patient.birthDate}',
      if (patient.sex != null) 'Sexo: ${patient.sex!.wireName}',
    ];
    return AppSectionCard(
      child: Row(
        children: [
          CircleAvatar(
            child: Text(
              patient.displayName.trim().isEmpty
                  ? '?'
                  : patient.displayName.trim()[0].toUpperCase(),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(patient.displayName, style: theme.textTheme.titleMedium),
                if (details.isNotEmpty)
                  Text(
                    details.join(' · '),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EncounterCard extends StatelessWidget {
  const _EncounterCard({
    required this.encounter,
    required this.notes,
    required this.onOpenNote,
  });

  final Encounter encounter;
  final List<Note> notes;
  final ValueChanged<Note> onOpenNote;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.md,
          AppSpacing.xs,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              formatClinicalTimestamp(encounter.occurredAt),
              style: theme.textTheme.titleSmall,
            ),
            Text(
              [
                encounter.type.name,
                if (encounter.reason != null) encounter.reason!,
                if (encounter.specialty != null) encounter.specialty!,
              ].join(' · '),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (notes.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: AppSpacing.xs),
                child: Text('Sin notas en este episodio'),
              ),
            for (final note in notes)
              _NoteTile(note: note, onTap: onOpenNote),
          ],
        ),
      ),
    );
  }
}

class _NoteTile extends StatelessWidget {
  const _NoteTile({required this.note, required this.onTap});

  final Note note;
  final ValueChanged<Note> onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        note.status == NoteStatus.finalized
            ? Icons.check_circle_outline
            : Icons.edit_note,
      ),
      title: Text(note.title.trim().isEmpty ? 'Nota sin título' : note.title),
      subtitle: Text(formatClinicalTimestamp(note.updatedAt)),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => onTap(note),
    );
  }
}
