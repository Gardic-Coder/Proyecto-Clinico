import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../calculators/calculators.dart';
import '../../design_system/design_system.dart';
import 'calculator_category_metadata.dart';
import 'calculator_favorites_controller.dart';

/// Pantalla de formulario dinámico, ejecución y resultado para cualquier
/// [CalculatorDefinition] (#21).
class CalculatorDetailScreen extends StatefulWidget {
  const CalculatorDetailScreen({
    super.key,
    required this.definition,
    this.favorites,
    this.engine,
    this.clock,
  });

  final CalculatorDefinition definition;
  final CalculatorFavoritesController? favorites;
  final CalculatorEngine? engine;
  final DateTime Function()? clock;

  @override
  State<CalculatorDetailScreen> createState() => _CalculatorDetailScreenState();
}

class _CalculatorDetailScreenState extends State<CalculatorDetailScreen> {
  late final CalculatorEngine _engine;
  late final DateTime Function() _clock;

  final Map<String, TextEditingController> _numberControllers = {};
  final Map<String, String> _selectedUnits = {};
  final Map<String, String?> _selectValues = {};
  final Map<String, bool> _boolValues = {};
  final Map<String, DateTime?> _dateValues = {};
  final Map<String, String> _outputUnits = {};

  Map<String, String> _fieldErrors = const {};
  CalculationResult? _result;

  @override
  void initState() {
    super.initState();
    _engine = widget.engine ?? CalculatorEngine();
    _clock = widget.clock ?? DateTime.now;
    _initializeFields();
  }

  void _initializeFields() {
    for (final input in widget.definition.inputs) {
      switch (input.type) {
        case CalculatorInputType.number:
          final initialText = input.defaultValue is num
              ? _formatInitialNumber(input.defaultValue! as num)
              : '';
          _numberControllers[input.key] = TextEditingController(
            text: initialText,
          );
          final defaultUnit = input.effectiveDefaultUnit;
          if (defaultUnit != null && defaultUnit.isNotEmpty) {
            _selectedUnits[input.key] = defaultUnit;
          }
        case CalculatorInputType.select:
          final rawDefault = input.defaultValue?.toString();
          final hasDefault = rawDefault != null &&
              input.options.any((o) => o.value == rawDefault);
          _selectValues[input.key] = hasDefault ? rawDefault : null;
        case CalculatorInputType.boolean:
          _boolValues[input.key] = input.defaultValue is bool
              ? input.defaultValue! as bool
              : false;
        case CalculatorInputType.date:
          if (input.defaultToday) {
            final now = _clock();
            _dateValues[input.key] = DateTime(now.year, now.month, now.day);
          } else if (input.defaultValue is String) {
            try {
              final parsed = DateValue.parseIso(input.defaultValue! as String);
              _dateValues[input.key] = DateTime(
                parsed.value.year,
                parsed.value.month,
                parsed.value.day,
              );
            } catch (_) {
              _dateValues[input.key] = null;
            }
          } else {
            _dateValues[input.key] = null;
          }
      }
    }

    for (final output in widget.definition.outputs) {
      if (output.unit != null && output.unit!.isNotEmpty) {
        _outputUnits[output.key] = output.unit!;
      }
    }
  }

  @override
  void dispose() {
    for (final ctrl in _numberControllers.values) {
      ctrl.dispose();
    }
    super.dispose();
  }

  void _resetForm() {
    for (final input in widget.definition.inputs) {
      switch (input.type) {
        case CalculatorInputType.number:
          final initialText = input.defaultValue is num
              ? _formatInitialNumber(input.defaultValue! as num)
              : '';
          _numberControllers[input.key]?.text = initialText;
          final defaultUnit = input.effectiveDefaultUnit;
          if (defaultUnit != null && defaultUnit.isNotEmpty) {
            _selectedUnits[input.key] = defaultUnit;
          }
        case CalculatorInputType.select:
          final rawDefault = input.defaultValue?.toString();
          final hasDefault = rawDefault != null &&
              input.options.any((o) => o.value == rawDefault);
          _selectValues[input.key] = hasDefault ? rawDefault : null;
        case CalculatorInputType.boolean:
          _boolValues[input.key] = input.defaultValue is bool
              ? input.defaultValue! as bool
              : false;
        case CalculatorInputType.date:
          if (input.defaultToday) {
            final now = _clock();
            _dateValues[input.key] = DateTime(now.year, now.month, now.day);
          } else {
            _dateValues[input.key] = null;
          }
      }
    }
    for (final output in widget.definition.outputs) {
      if (output.unit != null && output.unit!.isNotEmpty) {
        _outputUnits[output.key] = output.unit!;
      }
    }
    setState(() {
      _fieldErrors = const {};
      _result = null;
    });
  }

  void _calculate() {
    FocusScope.of(context).unfocus();

    final inputs = <String, CalculatorInputValue>{};
    final parseErrors = <String, String>{};

    for (final spec in widget.definition.inputs) {
      switch (spec.type) {
        case CalculatorInputType.number:
          final rawText = (_numberControllers[spec.key]?.text ?? '').trim();
          if (rawText.isEmpty) {
            if (spec.required && spec.defaultValue == null) {
              parseErrors[spec.key] = '${spec.label} es obligatorio.';
            }
            continue;
          }
          final normalized = rawText.replaceAll(',', '.');
          final parsed = double.tryParse(normalized);
          if (parsed == null || !parsed.isFinite) {
            parseErrors[spec.key] = 'Ingresa un número válido.';
            continue;
          }
          inputs[spec.key] = CalculatorInputValue.number(
            parsed,
            unit: _selectedUnits[spec.key],
          );

        case CalculatorInputType.select:
          final selected = _selectValues[spec.key];
          if (selected != null && selected.isNotEmpty) {
            inputs[spec.key] = CalculatorInputValue.select(selected);
          }

        case CalculatorInputType.boolean:
          inputs[spec.key] = CalculatorInputValue.boolean(
            _boolValues[spec.key] ?? false,
          );

        case CalculatorInputType.date:
          final chosen = _dateValues[spec.key];
          if (chosen != null) {
            inputs[spec.key] = CalculatorInputValue.date(chosen);
          }
      }
    }

    if (parseErrors.isNotEmpty) {
      setState(() {
        _fieldErrors = parseErrors;
        _result = null;
      });
      return;
    }

    final result = _engine.evaluate(
      widget.definition,
      inputs,
      now: _clock(),
      outputUnits: _outputUnits,
    );

    final errorsByKey = <String, String>{
      for (final err in result.fieldErrors) err.inputKey: err.message,
    };

    setState(() {
      _fieldErrors = errorsByKey;
      _result = result;
    });
  }

  Future<void> _pickDate(CalculatorInput spec) async {
    final now = _clock();
    final current = _dateValues[spec.key] ?? now;
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(1900),
      lastDate: DateTime(now.year + 10, 12, 31),
      helpText: spec.label,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _dateValues[spec.key] = DateTime(picked.year, picked.month, picked.day);
      _fieldErrors = {..._fieldErrors}..remove(spec.key);
    });
  }

  Future<void> _copyResult(CalculationResult result) async {
    final buffer = StringBuffer()..writeln(widget.definition.title);
    for (final output in result.outputs) {
      final unitSuffix =
          output.unit != null && output.unit!.isNotEmpty ? ' ${output.unit}' : '';
      buffer.writeln('${output.label}: ${output.formattedValue}$unitSuffix');
      if (output.interpretation != null) {
        buffer.writeln('Interpretación: ${output.interpretation!.label}');
      }
    }
    await Clipboard.setData(ClipboardData(text: buffer.toString().trim()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Resultado copiado al portapapeles'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final def = widget.definition;
    final theme = Theme.of(context);
    final favorites = widget.favorites;

    return Scaffold(
      appBar: AppBar(
        title: Text(def.shortTitle ?? def.title),
        actions: [
          if (favorites != null)
            ListenableBuilder(
              listenable: favorites,
              builder: (context, _) {
                final isFav = favorites.isFavorite(def.id);
                return IconButton(
                  tooltip:
                      isFav ? 'Quitar de favoritos' : 'Añadir a favoritos',
                  icon: Icon(
                    isFav ? Icons.star : Icons.star_border,
                    color: isFav ? theme.colorScheme.primary : null,
                  ),
                  onPressed: () => favorites.toggle(def.id),
                );
              },
            ),
          IconButton(
            tooltip: 'Limpiar campos',
            icon: const Icon(Icons.refresh),
            onPressed: _resetForm,
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: AppSpacing.screenPadding,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppSpacing.contentMaxWidth,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(context, def),
                  const SizedBox(height: AppSpacing.md),
                  _buildFormCard(context, def),
                  AnimatedSize(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: _result != null
                        ? Padding(
                            padding: const EdgeInsets.only(top: AppSpacing.md),
                            child: _buildResultSection(context, def, _result!),
                          )
                        : const SizedBox.shrink(),
                  ),
                  if (def.clinicalNote != null &&
                      def.clinicalNote!.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.md),
                    AppInlineBanner(
                      tone: AppBannerTone.info,
                      title: 'Nota clínica',
                      message: def.clinicalNote!,
                    ),
                  ],
                  if (def.references.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.md),
                    _buildReferencesCard(context, def.references),
                  ],
                  const SizedBox(height: AppSpacing.xl),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, CalculatorDefinition def) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final categoryLabel = CalculatorCategoryMetadata.labelFor(def.category);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: AppSpacing.xs,
          runSpacing: AppSpacing.xxs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.xs + 2,
                vertical: AppSpacing.xxs,
              ),
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                borderRadius: AppRadius.pillAll,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    CalculatorCategoryMetadata.iconFor(def.category),
                    size: 14,
                    color: scheme.onPrimaryContainer,
                  ),
                  const SizedBox(width: AppSpacing.xxs),
                  Text(
                    categoryLabel,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onPrimaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            if (def.origin == CalculatorOrigin.user)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xs,
                  vertical: AppSpacing.xxs,
                ),
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer,
                  borderRadius: AppRadius.pillAll,
                ),
                child: Text(
                  'Personalizada',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSecondaryContainer,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(def.title, style: theme.textTheme.titleLarge),
        if (def.description.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.xxs),
          Text(def.description, style: theme.textTheme.bodyMedium),
        ],
      ],
    );
  }

  Widget _buildFormCard(BuildContext context, CalculatorDefinition def) {
    return AppSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AppSectionHeader(
            title: 'Parámetros',
            padding: EdgeInsets.only(bottom: AppSpacing.sm),
          ),
          for (var i = 0; i < def.inputs.length; i++) ...[
            if (i > 0) const SizedBox(height: AppSpacing.md),
            _buildInputField(context, def.inputs[i]),
          ],
          const SizedBox(height: AppSpacing.lg),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  key: const ValueKey('calculator-submit-button'),
                  onPressed: _calculate,
                  icon: const Icon(Icons.calculate_outlined),
                  label: const Text('Calcular'),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              OutlinedButton(
                key: const ValueKey('calculator-reset-button'),
                onPressed: _resetForm,
                child: const Text('Limpiar'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInputField(BuildContext context, CalculatorInput spec) {
    switch (spec.type) {
      case CalculatorInputType.number:
        return _buildNumberField(context, spec);
      case CalculatorInputType.select:
        return _buildSelectField(context, spec);
      case CalculatorInputType.boolean:
        return _buildBooleanField(context, spec);
      case CalculatorInputType.date:
        return _buildDateField(context, spec);
    }
  }

  Widget _buildNumberField(BuildContext context, CalculatorInput spec) {
    final theme = Theme.of(context);
    final semantic = MedNexoSemanticColors.of(context);
    final units = spec.selectableUnits;
    final selectedUnit = _selectedUnits[spec.key];
    final errorText = _fieldErrors[spec.key];

    Widget? unitTrailing;
    if (units.length > 1) {
      unitTrailing = Padding(
        padding: const EdgeInsets.only(right: AppSpacing.xs),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            key: ValueKey('calc-unit-${spec.key}'),
            value: units.contains(selectedUnit) ? selectedUnit : units.first,
            isDense: true,
            borderRadius: AppRadius.smAll,
            items: [
              for (final unit in units)
                DropdownMenuItem(
                  value: unit,
                  child: Text(unit, style: theme.textTheme.labelLarge),
                ),
            ],
            onChanged: (next) {
              if (next == null) return;
              setState(() {
                _selectedUnits[spec.key] = next;
                _fieldErrors = {..._fieldErrors}..remove(spec.key);
              });
            },
          ),
        ),
      );
    } else if (units.length == 1) {
      unitTrailing = Padding(
        padding: const EdgeInsets.only(right: AppSpacing.sm),
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xs,
            vertical: AppSpacing.xxs,
          ),
          decoration: BoxDecoration(
            color: semantic.surfaceSubtle,
            borderRadius: AppRadius.smAll,
          ),
          child: Text(
            units.first,
            style: theme.textTheme.labelMedium,
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: ValueKey('calc-input-${spec.key}'),
          controller: _numberControllers[spec.key],
          keyboardType: const TextInputType.numberWithOptions(
            decimal: true,
            signed: true,
          ),
          textInputAction: TextInputAction.next,
          onChanged: (_) {
            if (_fieldErrors.containsKey(spec.key)) {
              setState(() {
                _fieldErrors = {..._fieldErrors}..remove(spec.key);
              });
            }
          },
          decoration: InputDecoration(
            labelText: spec.required ? spec.label : '${spec.label} (opcional)',
            hintText: spec.hint,
            helperText: spec.description,
            helperMaxLines: 2,
            errorText: errorText,
            errorMaxLines: 3,
            suffixIcon: unitTrailing,
            suffixIconConstraints: const BoxConstraints(minHeight: 36),
          ),
        ),
      ],
    );
  }

  Widget _buildSelectField(BuildContext context, CalculatorInput spec) {
    final theme = Theme.of(context);
    final selected = _selectValues[spec.key];
    final errorText = _fieldErrors[spec.key];

    if (spec.options.length <= 3) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            spec.required ? spec.label : '${spec.label} (opcional)',
            style: theme.textTheme.labelLarge,
          ),
          const SizedBox(height: AppSpacing.xs),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<String>(
              key: ValueKey('calc-input-${spec.key}'),
              emptySelectionAllowed: true,
              showSelectedIcon: false,
              segments: [
                for (final opt in spec.options)
                  ButtonSegment<String>(
                    value: opt.value,
                    label: Text(opt.label),
                  ),
              ],
              selected: selected != null ? {selected} : const {},
              onSelectionChanged: (values) {
                setState(() {
                  _selectValues[spec.key] =
                      values.isEmpty ? null : values.first;
                  _fieldErrors = {..._fieldErrors}..remove(spec.key);
                });
              },
            ),
          ),
          if (spec.description != null && spec.description!.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xxs),
            Text(spec.description!, style: theme.textTheme.bodySmall),
          ],
          if (errorText != null) ...[
            const SizedBox(height: AppSpacing.xxs),
            Text(
              errorText,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
        ],
      );
    }

    return DropdownButtonFormField<String>(
      key: ValueKey('calc-input-${spec.key}'),
      initialValue: selected,
      decoration: InputDecoration(
        labelText: spec.required ? spec.label : '${spec.label} (opcional)',
        helperText: spec.description,
        errorText: errorText,
      ),
      items: [
        for (final opt in spec.options)
          DropdownMenuItem<String>(
            value: opt.value,
            child: Text(opt.label),
          ),
      ],
      onChanged: (next) {
        setState(() {
          _selectValues[spec.key] = next;
          _fieldErrors = {..._fieldErrors}..remove(spec.key);
        });
      },
    );
  }

  Widget _buildBooleanField(BuildContext context, CalculatorInput spec) {
    final semantic = MedNexoSemanticColors.of(context);
    final value = _boolValues[spec.key] ?? false;

    return Container(
      decoration: BoxDecoration(
        borderRadius: AppRadius.smAll,
        border: Border.all(color: semantic.borderSubtle),
      ),
      child: SwitchListTile(
        key: ValueKey('calc-input-${spec.key}'),
        title: Text(spec.label),
        subtitle: spec.description != null && spec.description!.isNotEmpty
            ? Text(spec.description!)
            : null,
        value: value,
        onChanged: (next) {
          setState(() {
            _boolValues[spec.key] = next;
            _fieldErrors = {..._fieldErrors}..remove(spec.key);
          });
        },
      ),
    );
  }

  Widget _buildDateField(BuildContext context, CalculatorInput spec) {
    final theme = Theme.of(context);
    final selected = _dateValues[spec.key];
    final errorText = _fieldErrors[spec.key];
    final displayText = selected != null
        ? _formatDisplayDate(selected)
        : 'Seleccionar fecha';

    return InkWell(
      key: ValueKey('calc-input-${spec.key}'),
      borderRadius: AppRadius.smAll,
      onTap: () => _pickDate(spec),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: spec.required ? spec.label : '${spec.label} (opcional)',
          helperText: spec.description,
          errorText: errorText,
          prefixIcon: const Icon(Icons.calendar_today_outlined, size: 20),
          suffixIcon: !spec.required && selected != null
              ? IconButton(
                  tooltip: 'Quitar fecha',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () {
                    setState(() {
                      _dateValues[spec.key] = null;
                    });
                  },
                )
              : null,
        ),
        child: Text(
          displayText,
          style: selected != null
              ? AppTypography.tabular(theme.textTheme.bodyLarge!)
              : theme.textTheme.bodyLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
        ),
      ),
    );
  }

  Widget _buildResultSection(
    BuildContext context,
    CalculatorDefinition def,
    CalculationResult result,
  ) {
    if (result.evaluationError != null) {
      return AppInlineBanner(
        tone: AppBannerTone.error,
        title: 'No se pudo completar el cálculo',
        message: result.evaluationError!,
      );
    }

    if (!result.isSuccess) {
      return const AppInlineBanner(
        tone: AppBannerTone.error,
        message: 'Revisa los campos marcados para continuar.',
      );
    }

    final primary = result.primaryOutput;
    final secondaryOutputs = result.outputs
        .where((o) => primary == null || o.key != primary.key)
        .toList(growable: false);
    final hasTrace =
        result.unitConversions.isNotEmpty || result.visibleSteps.isNotEmpty;

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSectionCard(
          backgroundColor: scheme.primaryContainer.withValues(
            alpha: isDark ? 0.24 : 0.34,
          ),
          borderColor: scheme.primary.withValues(alpha: 0.35),
          accentColor: scheme.primary,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      primary?.label ?? 'Resultado',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('calculator-copy-result'),
                    tooltip: 'Copiar resultado',
                    icon: const Icon(Icons.copy_outlined, size: 20),
                    onPressed: () => _copyResult(result),
                  ),
                ],
              ),
              if (primary != null) ...[
                const SizedBox(height: AppSpacing.xs),
                _buildPrimaryOutputDisplay(context, def, primary),
                if (primary.interpretation != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  _buildInterpretationBanner(primary.interpretation!),
                ],
              ],
              if (secondaryOutputs.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.md),
                const Divider(height: 1),
                const SizedBox(height: AppSpacing.sm),
                for (var i = 0; i < secondaryOutputs.length; i++) ...[
                  if (i > 0) const SizedBox(height: AppSpacing.xs),
                  _buildSecondaryOutputRow(
                    context,
                    def,
                    secondaryOutputs[i],
                  ),
                ],
              ],
            ],
          ),
        ),
        if (result.warnings.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.sm),
          for (var i = 0; i < result.warnings.length; i++) ...[
            if (i > 0) const SizedBox(height: AppSpacing.xs),
            AppInlineBanner(
              tone: AppBannerTone.warning,
              title: 'Aviso clínico',
              message: result.warnings[i].message,
            ),
          ],
        ],
        if (hasTrace) ...[
          const SizedBox(height: AppSpacing.sm),
          _buildTraceExpansion(context, result),
        ],
      ],
    );
  }

  Widget _buildPrimaryOutputDisplay(
    BuildContext context,
    CalculatorDefinition def,
    EvaluatedOutput output,
  ) {
    final theme = Theme.of(context);
    final outSpec = _findOutputSpec(def, output.key);
    final selectableUnits = _selectableOutputUnits(outSpec);

    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: AppSpacing.xs,
      runSpacing: AppSpacing.xxs,
      children: [
        Text(
          output.formattedValue,
          key: ValueKey('calc-output-${output.key}'),
          style: AppTypography.tabular(
            theme.textTheme.headlineMedium!.copyWith(
              fontSize: 32,
              fontWeight: FontWeight.w700,
              color: theme.colorScheme.primary,
            ),
          ),
        ),
        if (selectableUnits.length > 1)
          DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              key: ValueKey('calc-output-unit-${output.key}'),
              value: selectableUnits.contains(output.unit)
                  ? output.unit
                  : selectableUnits.first,
              isDense: true,
              borderRadius: AppRadius.smAll,
              items: [
                for (final unit in selectableUnits)
                  DropdownMenuItem(
                    value: unit,
                    child: Text(unit, style: theme.textTheme.titleSmall),
                  ),
              ],
              onChanged: (next) {
                if (next == null) return;
                setState(() {
                  _outputUnits[output.key] = next;
                });
                _calculate();
              },
            ),
          )
        else if (output.unit != null && output.unit!.isNotEmpty)
          Text(
            output.unit!,
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }

  Widget _buildSecondaryOutputRow(
    BuildContext context,
    CalculatorDefinition def,
    EvaluatedOutput output,
  ) {
    final theme = Theme.of(context);
    final outSpec = _findOutputSpec(def, output.key);
    final selectableUnits = _selectableOutputUnits(outSpec);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Text(
            output.label,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.xs),
        Text(
          output.formattedValue,
          key: ValueKey('calc-output-${output.key}'),
          style: AppTypography.tabular(theme.textTheme.titleMedium!),
        ),
        if (selectableUnits.length > 1) ...[
          const SizedBox(width: AppSpacing.xxs),
          DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              key: ValueKey('calc-output-unit-${output.key}'),
              value: selectableUnits.contains(output.unit)
                  ? output.unit
                  : selectableUnits.first,
              isDense: true,
              borderRadius: AppRadius.smAll,
              items: [
                for (final unit in selectableUnits)
                  DropdownMenuItem(
                    value: unit,
                    child: Text(unit, style: theme.textTheme.labelMedium),
                  ),
              ],
              onChanged: (next) {
                if (next == null) return;
                setState(() {
                  _outputUnits[output.key] = next;
                });
                _calculate();
              },
            ),
          ),
        ] else if (output.unit != null && output.unit!.isNotEmpty) ...[
          const SizedBox(width: AppSpacing.xxs),
          Text(output.unit!, style: theme.textTheme.bodySmall),
        ],
      ],
    );
  }

  Widget _buildInterpretationBanner(InterpretationRule interpretation) {
    final tone = switch (interpretation.severity) {
      InterpretationSeverity.normal => AppBannerTone.success,
      InterpretationSeverity.info => AppBannerTone.info,
      InterpretationSeverity.warning => AppBannerTone.warning,
      InterpretationSeverity.critical => AppBannerTone.error,
    };

    return AppInlineBanner(
      tone: tone,
      title: interpretation.detail != null ? interpretation.label : null,
      message: interpretation.detail ?? interpretation.label,
    );
  }

  Widget _buildTraceExpansion(
    BuildContext context,
    CalculationResult result,
  ) {
    final theme = Theme.of(context);
    final semantic = MedNexoSemanticColors.of(context);
    final totalItems =
        result.unitConversions.length + result.visibleSteps.length;

    return AppSectionCard(
      padding: EdgeInsets.zero,
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: const ValueKey('calculator-steps-expansion'),
          tilePadding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          childrenPadding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            0,
            AppSpacing.md,
            AppSpacing.md,
          ),
          leading: Icon(
            Icons.receipt_long_outlined,
            size: 20,
            color: theme.colorScheme.primary,
          ),
          title: Text(
            'Pasos y conversiones',
            style: theme.textTheme.titleSmall,
          ),
          subtitle: Text(
            '$totalItems detalle(s) del cálculo',
            style: theme.textTheme.bodySmall,
          ),
          children: [
            if (result.unitConversions.isNotEmpty) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Conversiones de unidad',
                  style: theme.textTheme.labelMedium,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              for (final conv in result.unitConversions)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.xxs),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          conv.inputLabel,
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                      Text(
                        '${_trimNum(conv.originalValue)} ${conv.originalUnit} → ${_trimNum(conv.canonicalValue)} ${conv.canonicalUnit}',
                        style: AppTypography.tabular(
                          theme.textTheme.bodySmall!.copyWith(
                            color: theme.colorScheme.onSurface,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (result.visibleSteps.isNotEmpty) ...[
                Divider(height: AppSpacing.md, color: semantic.borderSubtle),
              ],
            ],
            if (result.visibleSteps.isNotEmpty) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Pasos intermedios',
                  style: theme.textTheme.labelMedium,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              for (final step in result.visibleSteps)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.xxs),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          step.label,
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                      Text(
                        step.unit != null && step.unit!.isNotEmpty
                            ? '${step.formattedValue} ${step.unit}'
                            : step.formattedValue,
                        style: AppTypography.tabular(
                          theme.textTheme.bodySmall!.copyWith(
                            color: theme.colorScheme.onSurface,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildReferencesCard(
    BuildContext context,
    List<CalculatorReference> references,
  ) {
    final theme = Theme.of(context);
    return AppSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AppSectionHeader(
            title: 'Referencias clínicas',
            padding: EdgeInsets.only(bottom: AppSpacing.xs),
          ),
          for (var i = 0; i < references.length; i++) ...[
            if (i > 0) const SizedBox(height: AppSpacing.xs),
            Text(
              references[i].label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (references[i].citation != null &&
                references[i].citation!.isNotEmpty)
              Text(
                references[i].citation!,
                style: theme.textTheme.bodySmall,
              ),
          ],
        ],
      ),
    );
  }

  CalculatorOutput? _findOutputSpec(CalculatorDefinition def, String key) {
    for (final out in def.outputs) {
      if (out.key == key) return out;
    }
    return null;
  }

  List<String> _selectableOutputUnits(CalculatorOutput? outSpec) {
    if (outSpec == null || outSpec.unit == null || outSpec.unit!.isEmpty) {
      return const [];
    }
    if (outSpec.allowedUnits.isNotEmpty) return outSpec.allowedUnits;
    if (outSpec.customUnits.isNotEmpty) {
      return [outSpec.unit!, ...outSpec.customUnits.map((u) => u.symbol)];
    }
    return [outSpec.unit!];
  }

  static String _formatInitialNumber(num value) {
    if (value == value.roundToDouble()) {
      return value.toInt().toString();
    }
    return value.toString();
  }

  static String _trimNum(double value) {
    const policy = RoundingPolicy(
      decimals: 3,
      mode: RoundingMode.halfUp,
      stripTrailingZeros: true,
    );
    return policy.apply(value).formatted;
  }

  static String _formatDisplayDate(DateTime date) {
    final d = date.day.toString().padLeft(2, '0');
    final m = date.month.toString().padLeft(2, '0');
    final y = date.year.toString().padLeft(4, '0');
    return '$d/$m/$y';
  }
}
