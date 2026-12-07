import 'package:flutter/material.dart';

import '../../design_system/design_system.dart';
import '../../platform/storage/clinical_storage.dart';
import '../../storage/uuid_v7.dart';
import '../../patients/models/patient.dart';

/// Hoja de selección/búsqueda de paciente activo (#208).
class PatientSelectorSheet extends StatefulWidget {
  const PatientSelectorSheet({
    super.key,
    required this.repository,
    this.selectedPatientId,
  });

  final PatientRepository repository;
  final String? selectedPatientId;

  static Future<Patient?> show(
    BuildContext context, {
    required PatientRepository repository,
    String? selectedPatientId,
  }) {
    return showModalBottomSheet<Patient>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => PatientSelectorSheet(
        repository: repository,
        selectedPatientId: selectedPatientId,
      ),
    );
  }

  @override
  State<PatientSelectorSheet> createState() => _PatientSelectorSheetState();
}

class _PatientSelectorSheetState extends State<PatientSelectorSheet> {
  final _search = TextEditingController();
  List<Patient> _patients = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load('');
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load(String query) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = query.trim().isEmpty
          ? await widget.repository.listPatients(
              includePlaceholder: false,
              limit: 100,
            )
          : await widget.repository.searchPatients(
              query.trim(),
              includePlaceholder: false,
            );
      if (!mounted) return;
      setState(() {
        _patients = results;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'No se pudieron buscar pacientes: $e';
      });
    }
  }

  Future<void> _createPatient() async {
    final draft = await showDialog<_PatientDraft>(
      context: context,
      builder: (_) => const _CreatePatientDialog(),
    );
    if (draft == null || !mounted) return;
    final now = DateTime.now().toUtc();
    final patient = Patient(
      id: UuidV7.generate(),
      displayName: draft.name,
      documentNumber: draft.document,
      phone: draft.phone,
      createdAt: now,
      updatedAt: now,
    );
    try {
      await widget.repository.savePatient(patient);
      if (!mounted) return;
      Navigator.of(context).pop(patient);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'No se pudo crear el paciente: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: FractionallySizedBox(
        heightFactor: 0.85,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            0,
            AppSpacing.md,
            AppSpacing.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const AppIconBadge(
                    icon: Icons.people_outline,
                    size: 34,
                    iconSize: 18,
                  ),
                  const SizedBox(width: AppSpacing.xs + 2),
                  Expanded(
                    child: Text(
                      'Paciente activo',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  FilledButton.tonalIcon(
                    key: const ValueKey('new_patient_from_selector'),
                    onPressed: _createPatient,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 38),
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm,
                      ),
                    ),
                    icon: const Icon(Icons.person_add_alt_1_outlined, size: 17),
                    label: const Text('Nuevo paciente'),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              TextField(
                key: const ValueKey('patient_search_field'),
                controller: _search,
                autofocus: true,
                onChanged: _load,
                decoration: const InputDecoration(
                  hintText: 'Buscar por nombre o documento…',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              if (_error != null)
                AppInlineBanner(
                  tone: AppBannerTone.error,
                  message: _error!,
                ),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : _patients.isEmpty
                        ? const AppEmptyState(
                            icon: Icons.person_search_outlined,
                            title: 'Sin pacientes',
                            description:
                                'Crea un paciente para vincular sus notas y '
                                'construir su historia local.',
                          )
                        : ListView.separated(
                            itemCount: _patients.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: AppSpacing.xs),
                            itemBuilder: (context, index) {
                              final patient = _patients[index];
                              final selected =
                                  patient.id == widget.selectedPatientId;
                              final scheme = theme.colorScheme;
                              final semantic =
                                  MedNexoSemanticColors.of(context);
                              final initial = patient.displayName.trim().isEmpty
                                  ? '?'
                                  : patient.displayName
                                      .trim()[0]
                                      .toUpperCase();
                              return Material(
                                color: selected
                                    ? scheme.primaryContainer
                                        .withValues(alpha: 0.45)
                                    : scheme.surface,
                                shape: RoundedRectangleBorder(
                                  borderRadius: AppRadius.mdAll,
                                  side: BorderSide(
                                    color: selected
                                        ? scheme.primary.withValues(alpha: 0.4)
                                        : semantic.borderSubtle,
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: ListTile(
                                  leading: CircleAvatar(
                                    backgroundColor: selected
                                        ? scheme.primary
                                        : scheme.primaryContainer,
                                    foregroundColor: selected
                                        ? scheme.onPrimary
                                        : scheme.onPrimaryContainer,
                                    child: Text(
                                      initial,
                                      style:
                                          theme.textTheme.titleSmall?.copyWith(
                                        color: selected
                                            ? scheme.onPrimary
                                            : scheme.onPrimaryContainer,
                                      ),
                                    ),
                                  ),
                                  title: Text(patient.displayName),
                                  subtitle: patient.documentNumber == null
                                      ? null
                                      : Text(
                                          '${patient.documentType?.wireName ?? 'Doc'}: '
                                          '${patient.documentNumber}',
                                        ),
                                  trailing: selected
                                      ? Icon(
                                          Icons.check_circle,
                                          color: scheme.primary,
                                        )
                                      : null,
                                  selected: selected,
                                  onTap: () =>
                                      Navigator.of(context).pop(patient),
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
  }
}

class _PatientDraft {
  const _PatientDraft({
    required this.name,
    this.document,
    this.phone,
  });

  final String name;
  final String? document;
  final String? phone;
}

class _CreatePatientDialog extends StatefulWidget {
  const _CreatePatientDialog();

  @override
  State<_CreatePatientDialog> createState() => _CreatePatientDialogState();
}

class _CreatePatientDialogState extends State<_CreatePatientDialog> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _document = TextEditingController();
  final _phone = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _document.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(
      _PatientDraft(
        name: _name.text.trim(),
        document: _document.text.trim().isEmpty
            ? null
            : _document.text.trim(),
        phone: _phone.text.trim().isEmpty ? null : _phone.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Nuevo paciente'),
      content: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              key: const ValueKey('new_patient_name'),
              controller: _name,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Nombre completo',
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'El nombre es obligatorio.'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _document,
              decoration: const InputDecoration(
                labelText: 'Documento (opcional)',
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _phone,
              decoration: const InputDecoration(
                labelText: 'Teléfono (opcional)',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Crear')),
      ],
    );
  }
}
