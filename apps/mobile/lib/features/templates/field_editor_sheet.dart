import 'package:flutter/material.dart';

import '../../design_system/design_system.dart';
import '../../templates/models/field_definition.dart';
import '../../templates/models/field_type.dart';
import '../../templates/models/section_definition.dart';
import 'template_editor_helpers.dart';

/// Abre la hoja modal para crear o editar un [FieldDefinition] dentro del
/// editor de plantillas (#19).
Future<FieldDefinition?> showFieldEditorSheet(
  BuildContext context, {
  FieldDefinition? initial,
  required List<SectionDefinition> sections,
  required Set<String> usedFieldKeys,
  required int nextOrder,
  bool lockKey = false,
}) {
  return showModalBottomSheet<FieldDefinition>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheetContext) => _FieldEditorSheetBody(
      initial: initial,
      sections: sections,
      usedFieldKeys: usedFieldKeys,
      nextOrder: nextOrder,
      lockKey: lockKey,
    ),
  );
}

class _FieldEditorSheetBody extends StatefulWidget {
  const _FieldEditorSheetBody({
    this.initial,
    required this.sections,
    required this.usedFieldKeys,
    required this.nextOrder,
    required this.lockKey,
  });

  final FieldDefinition? initial;
  final List<SectionDefinition> sections;
  final Set<String> usedFieldKeys;
  final int nextOrder;
  final bool lockKey;

  @override
  State<_FieldEditorSheetBody> createState() => _FieldEditorSheetBodyState();
}

class _FieldEditorSheetBodyState extends State<_FieldEditorSheetBody> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _label;
  late final TextEditingController _description;
  late final TextEditingController _placeholder;
  late final TextEditingController _unit;
  late final TextEditingController _min;
  late final TextEditingController _max;
  late final TextEditingController _maxLength;
  final _newOption = TextEditingController();

  late FieldType _type;
  String? _sectionKey;
  late bool _required;
  late bool _integerOnly;
  late List<FieldOption> _options;
  String? _optionsError;

  bool get _isEditing => widget.initial != null;
  bool get _usesOptions =>
      _type == FieldType.select || _type == FieldType.multiselect;

  @override
  void initState() {
    super.initState();
    final init = widget.initial;
    _label = TextEditingController(text: init?.label ?? '');
    _description = TextEditingController(text: init?.description ?? '');
    _placeholder = TextEditingController(text: init?.placeholder ?? '');
    _unit = TextEditingController(text: init?.unit ?? '');
    _min = TextEditingController(
      text: init?.validation?.min != null ? _formatNum(init!.validation!.min!) : '',
    );
    _max = TextEditingController(
      text: init?.validation?.max != null ? _formatNum(init!.validation!.max!) : '',
    );
    _maxLength = TextEditingController(
      text: init?.validation?.maxLength?.toString() ?? '',
    );
    _type = init?.type ?? FieldType.text;
    _sectionKey =
        widget.sections.any((s) => s.key == init?.sectionKey) ? init?.sectionKey : null;
    _required = init?.required ?? false;
    _integerOnly = init?.validation?.integer ?? false;
    _options = [...(init?.options ?? const <FieldOption>[])];
  }

  @override
  void dispose() {
    _label.dispose();
    _description.dispose();
    _placeholder.dispose();
    _unit.dispose();
    _min.dispose();
    _max.dispose();
    _maxLength.dispose();
    _newOption.dispose();
    super.dispose();
  }

  static String _formatNum(double v) =>
      v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  void _addOption() {
    final text = _newOption.text.trim();
    if (text.isEmpty) return;
    final usedValues = _options.map((o) => o.value).toSet();
    final value = slugifyOptionValue(text, existingValues: usedValues);
    setState(() {
      _options.add(FieldOption(value: value, label: text));
      _newOption.clear();
      _optionsError = null;
    });
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    if (_usesOptions && _options.isEmpty) {
      setState(() {
        _optionsError = 'Agrega al menos una opción para este tipo de campo.';
      });
      return;
    }

    double? minVal;
    double? maxVal;
    if (_type == FieldType.number) {
      final minRaw = _min.text.trim().replaceAll(',', '.');
      final maxRaw = _max.text.trim().replaceAll(',', '.');
      if (minRaw.isNotEmpty) minVal = double.tryParse(minRaw);
      if (maxRaw.isNotEmpty) maxVal = double.tryParse(maxRaw);
    }

    int? maxLen;
    if (_type == FieldType.text || _type == FieldType.multiline) {
      final lenRaw = _maxLength.text.trim();
      if (lenRaw.isNotEmpty) maxLen = int.tryParse(lenRaw);
    }

    final validation = FieldValidation(
      min: minVal,
      max: maxVal,
      maxLength: maxLen,
      integer: _type == FieldType.number && _integerOnly,
    );

    final label = _label.text.trim();
    final key = (widget.lockKey && widget.initial != null)
        ? widget.initial!.key
        : (widget.initial != null
            ? widget.initial!.key
            : slugifyTemplateKey(label, existingKeys: widget.usedFieldKeys));

    final result = FieldDefinition(
      key: key,
      label: label,
      order: widget.initial?.order ?? widget.nextOrder,
      type: _type,
      description: _description.text.trim().isEmpty
          ? null
          : _description.text.trim(),
      placeholder: _placeholder.text.trim().isEmpty
          ? null
          : _placeholder.text.trim(),
      sectionKey: _sectionKey,
      required: _required,
      unit: _type == FieldType.number && _unit.text.trim().isNotEmpty
          ? _unit.text.trim()
          : null,
      options: _usesOptions ? List.unmodifiable(_options) : const [],
      validation: validation.isEmpty ? null : validation,
      subtype: widget.initial?.subtype,
      pii: widget.initial?.pii ?? false,
      aiHints: widget.initial?.aiHints ?? const [],
      defaultValue: widget.initial?.defaultValue,
    );

    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.md,
        0,
        AppSpacing.md,
        bottomInset + AppSpacing.md,
      ),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _isEditing ? 'Editar campo' : 'Nuevo campo',
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: AppSpacing.md),
              TextFormField(
                key: const ValueKey('field_label_input'),
                controller: _label,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Nombre del campo *',
                  hintText: 'Ej. Frecuencia cardíaca, Motivo de consulta',
                ),
                validator: (v) {
                  if (v == null || v.trim().isEmpty) {
                    return 'Ingresa un nombre para el campo.';
                  }
                  return null;
                },
              ),
              const SizedBox(height: AppSpacing.sm),
              DropdownButtonFormField<FieldType>(
                key: const ValueKey('field_type_dropdown'),
                initialValue: _type,
                decoration: const InputDecoration(labelText: 'Tipo de campo'),
                items: [
                  for (final t in FieldType.values)
                    DropdownMenuItem<FieldType>(
                      value: t,
                      child: Row(
                        children: [
                          Icon(fieldTypeIcon(t), size: 18),
                          const SizedBox(width: AppSpacing.xs),
                          Text(fieldTypeLabel(t)),
                        ],
                      ),
                    ),
                ],
                onChanged: (next) {
                  if (next == null) return;
                  setState(() {
                    _type = next;
                    _optionsError = null;
                  });
                },
              ),
              if (widget.sections.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.sm),
                DropdownButtonFormField<String?>(
                  key: const ValueKey('field_section_dropdown'),
                  initialValue: _sectionKey,
                  decoration: const InputDecoration(labelText: 'Sección'),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('Sin sección'),
                    ),
                    for (final s in widget.sections)
                      DropdownMenuItem<String?>(
                        value: s.key,
                        child: Text(s.title),
                      ),
                  ],
                  onChanged: (next) => setState(() => _sectionKey = next),
                ),
              ],
              const SizedBox(height: AppSpacing.xs),
              SwitchListTile(
                key: const ValueKey('field_required_switch'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Campo obligatorio'),
                subtitle: const Text(
                  'Se exigirá antes de guardar una nota con esta plantilla.',
                ),
                value: _required,
                onChanged: (v) => setState(() => _required = v),
              ),
              if (_type == FieldType.number) ...[
                const SizedBox(height: AppSpacing.xs),
                TextFormField(
                  key: const ValueKey('field_unit_input'),
                  controller: _unit,
                  decoration: const InputDecoration(
                    labelText: 'Unidad (opcional)',
                    hintText: 'Ej. mmHg, °C, lpm, mg/dL',
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        key: const ValueKey('field_min_input'),
                        controller: _min,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Mínimo',
                        ),
                        validator: (v) {
                          final raw = (v ?? '').trim().replaceAll(',', '.');
                          if (raw.isEmpty) return null;
                          if (double.tryParse(raw) == null) {
                            return 'Número inválido';
                          }
                          return null;
                        },
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: TextFormField(
                        key: const ValueKey('field_max_input'),
                        controller: _max,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Máximo',
                        ),
                        validator: (v) {
                          final raw = (v ?? '').trim().replaceAll(',', '.');
                          if (raw.isEmpty) return null;
                          final maxNum = double.tryParse(raw);
                          if (maxNum == null) return 'Número inválido';
                          final minNum = double.tryParse(
                            _min.text.trim().replaceAll(',', '.'),
                          );
                          if (minNum != null && maxNum < minNum) {
                            return 'Debe ser >= mínimo';
                          }
                          return null;
                        },
                      ),
                    ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Solo números enteros'),
                  value: _integerOnly,
                  onChanged: (v) => setState(() => _integerOnly = v),
                ),
              ],
              if (_type == FieldType.text || _type == FieldType.multiline) ...[
                const SizedBox(height: AppSpacing.xs),
                TextFormField(
                  controller: _maxLength,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Longitud máxima (opcional)',
                    hintText: 'Ej. 200',
                  ),
                  validator: (v) {
                    final raw = (v ?? '').trim();
                    if (raw.isEmpty) return null;
                    final parsed = int.tryParse(raw);
                    if (parsed == null || parsed <= 0) {
                      return 'Debe ser un entero > 0';
                    }
                    return null;
                  },
                ),
              ],
              if (_usesOptions) ...[
                const SizedBox(height: AppSpacing.sm),
                Text('Opciones *', style: theme.textTheme.titleSmall),
                const SizedBox(height: AppSpacing.xs),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const ValueKey('field_new_option_input'),
                        controller: _newOption,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _addOption(),
                        decoration: const InputDecoration(
                          hintText: 'Agregar opción...',
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    FilledButton.tonalIcon(
                      key: const ValueKey('field_add_option_button'),
                      onPressed: _addOption,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Agregar'),
                    ),
                  ],
                ),
                if (_optionsError != null) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    _optionsError!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ],
                if (_options.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Wrap(
                    spacing: AppSpacing.xs,
                    runSpacing: AppSpacing.xs,
                    children: [
                      for (var i = 0; i < _options.length; i++)
                        InputChip(
                          label: Text(_options[i].label),
                          onDeleted: () => setState(() => _options.removeAt(i)),
                        ),
                    ],
                  ),
                ],
              ],
              const SizedBox(height: AppSpacing.sm),
              TextFormField(
                controller: _placeholder,
                decoration: const InputDecoration(
                  labelText: 'Texto de ayuda / placeholder (opcional)',
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              TextFormField(
                controller: _description,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Descripción breve (opcional)',
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Cancelar'),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: FilledButton(
                      key: const ValueKey('field_save_button'),
                      onPressed: _save,
                      child: Text(_isEditing ? 'Actualizar' : 'Agregar campo'),
                    ),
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
