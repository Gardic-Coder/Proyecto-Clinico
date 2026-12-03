import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/calculators/calculators.dart';

void main() {
  final validator = CalculatorValidator();

  CalculatorDefinition validBase() => const CalculatorDefinition(
        id: 'imc_demo',
        title: 'IMC Demo',
        category: 'antropometria',
        inputs: [
          CalculatorInput(
            key: 'peso',
            label: 'Peso',
            type: CalculatorInputType.number,
            unitDimension: UnitDimension.mass,
            canonicalUnit: 'kg',
            defaultUnit: 'kg',
            allowedUnits: ['kg', 'lb'],
            range: InputRange(min: 1, max: 500),
          ),
          CalculatorInput(
            key: 'talla',
            label: 'Talla',
            type: CalculatorInputType.number,
            unitDimension: UnitDimension.length,
            canonicalUnit: 'm',
            defaultUnit: 'cm',
            allowedUnits: ['cm', 'm'],
            range: InputRange(min: 0.3, max: 2.8),
          ),
        ],
        steps: [
          CalculatorStep(
            key: 'talla_m2',
            label: 'Talla²',
            expression: 'pow(talla, 2)',
          ),
        ],
        outputs: [
          CalculatorOutput(
            key: 'imc',
            label: 'IMC',
            expression: 'peso / talla_m2',
            unit: 'kg/m²',
            primary: true,
            interpretations: [
              InterpretationRule(
                condition: 'value < 18.5',
                label: 'Bajo peso',
                severity: InterpretationSeverity.warning,
              ),
              InterpretationRule(
                condition: 'value >= 18.5',
                label: 'No bajo peso',
                severity: InterpretationSeverity.normal,
              ),
            ],
          ),
        ],
      );

  group('CalculatorValidator — esquema, unidades, rangos y análisis estático', () {
    test('acepta una definición válida sin problemas', () {
      expect(validator.validate(validBase()), isEmpty);
      expect(() => validator.validateOrThrow(validBase()), returnsNormally);
    });

    test('rechaza contract_version inválido, id inválido y claves duplicadas/reservadas', () {
      final bad = validBase().copyWith(
        contractVersion: 99,
        id: 'ID Con Espacios!',
        inputs: const [
          CalculatorInput(
            key: 'value',
            label: 'Reservada',
            type: CalculatorInputType.number,
          ),
          CalculatorInput(
            key: 'peso',
            label: 'Peso 1',
            type: CalculatorInputType.number,
          ),
          CalculatorInput(
            key: 'peso',
            label: 'Peso duplicado',
            type: CalculatorInputType.number,
          ),
        ],
      );

      final codes = validator.validate(bad).map((i) => i.code).toSet();
      expect(
        codes,
        containsAll([
          'unsupported_contract_version',
          'invalid_id',
          'reserved_key',
          'duplicate_key',
        ]),
      );
    });

    test('detecta sintaxis rota, variables desconocidas, referencias hacia adelante y funciones prohibidas',
        () {
      final bad = validBase().copyWith(
        steps: const [
          CalculatorStep(
            key: 'paso_a',
            label: 'Paso A con referencia hacia adelante',
            expression: 'paso_b + 1',
          ),
          CalculatorStep(
            key: 'paso_b',
            label: 'Paso B',
            expression: 'eval(peso) + variable_fantasma',
          ),
          CalculatorStep(
            key: 'paso_c',
            label: 'Sintaxis rota',
            expression: 'peso + * 2',
          ),
        ],
      );

      final issues = validator.validate(bad);
      expect(
        issues.map((i) => i.code),
        containsAll(['unknown_variable', 'unknown_function', 'syntax_error']),
      );
      expect(
        () => validator.validateOrThrow(bad),
        throwsA(isA<CalculatorValidationException>()),
      );
    });

    test('detecta aridad inválida y marcadores inexistentes en plantillas de texto', () {
      final bad = validBase().copyWith(
        outputs: const [
          CalculatorOutput(
            key: 'resumen',
            label: 'Resumen',
            type: CalculatorOutputType.text,
            template: 'Resultado: {no_existe} y {peso}',
          ),
          CalculatorOutput(
            key: 'mala_aridad',
            label: 'Mala aridad',
            expression: 'pow(peso)',
          ),
        ],
      );

      final codes = validator.validate(bad).map((i) => i.code).toSet();
      expect(codes, containsAll(['unknown_template_variable', 'invalid_arity']));
    });

    test('valida unidades incompatibles, rangos invertidos y opciones select insuficientes', () {
      final bad = validBase().copyWith(
        inputs: const [
          CalculatorInput(
            key: 'peso',
            label: 'Peso',
            type: CalculatorInputType.number,
            unitDimension: UnitDimension.mass,
            canonicalUnit: 'kg',
            defaultUnit: 'm',
            allowedUnits: ['kg', 'mmHg'],
            range: InputRange(min: 200, max: 10, warningMin: 100, warningMax: 20),
          ),
          CalculatorInput(
            key: 'talla',
            label: 'Talla',
            type: CalculatorInputType.number,
          ),
          CalculatorInput(
            key: 'sexo',
            label: 'Sexo',
            type: CalculatorInputType.select,
            options: [SelectOption(value: 'f', label: 'Femenino')],
          ),
        ],
      );

      final codes = validator.validate(bad).map((i) => i.code).toSet();
      expect(
        codes,
        containsAll([
          'unknown_unit',
          'invalid_range',
          'invalid_warning_range',
          'insufficient_options',
        ]),
      );
    });
  });
}
