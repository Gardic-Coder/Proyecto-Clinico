import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/calculators/expression/eval_value.dart';
import 'package:mednexo/calculators/expression/evaluator.dart';
import 'package:mednexo/calculators/expression/parser.dart';

void main() {
  const parser = ExpressionParser();
  const evaluator = ExpressionEvaluator();

  double evalNum(
    String expr, {
    Map<String, EvalValue> vars = const {},
    Map<String, double> scores = const {},
    DateTime Function()? clock,
  }) {
    final res = evaluator.evaluateString(
      expr,
      variables: vars,
      optionScores: scores,
      clock: clock,
    );
    expect(res, isA<NumberValue>());
    return (res as NumberValue).value;
  }

  bool evalBool(
    String expr, {
    Map<String, EvalValue> vars = const {},
  }) {
    final res = evaluator.evaluateString(expr, variables: vars);
    expect(res, isA<BoolValue>());
    return (res as BoolValue).value;
  }

  group('ExpressionParser & ExpressionEvaluator — aritmética y precedencia', () {
    test('respeta precedencia de operadores y paréntesis', () {
      expect(evalNum('2 + 3 * 4'), 14.0);
      expect(evalNum('(2 + 3) * 4'), 20.0);
      expect(evalNum('10 - 3 - 2'), 5.0);
      expect(evalNum('20 / 4 / 2'), 2.5);
      expect(evalNum('17 % 5'), 2.0);
    });

    test('maneja potencia asociativa a derecha y unarios correctamente', () {
      expect(evalNum('2 ^ 3 ^ 2'), 512.0);
      expect(evalNum('-2 ^ 2'), -4.0);
      expect(evalNum('(-2) ^ 2'), 4.0);
      expect(evalNum('2 ^ -3'), closeTo(0.125, 1e-12));
      expect(evalNum('+5.5 + .5'), 6.0);
      expect(evalNum('1.5e2 + 5e-1'), 150.5);
    });

    test('expone constantes PI y E y permite introspección estática del AST', () {
      expect(evalNum('PI'), closeTo(math.pi, 1e-12));
      expect(evalNum('E'), closeTo(math.e, 1e-12));

      final parsed = parser.parse(
        "142 * pow(min(creatinina / kappa, 1), alpha) * if(sexo == 'female', 1.012, 1.0)",
      );
      expect(
        parsed.referencedVariables(),
        equals({'creatinina', 'kappa', 'alpha', 'sexo'}),
      );
      expect(
        parsed.referencedFunctions().map((f) => '${f.name}/${f.argCount}'),
        equals(['pow/2', 'min/2', 'if/3']),
      );
    });
  });

  group('Lógica, comparaciones y evaluación perezosa', () {
    test('evalúa comparaciones numéricas, de texto y cortocircuito && / ||', () {
      expect(
        evalBool(
          "sexo == 'female' && edad >= 18 && edad < 65",
          vars: {
            'sexo': const StringValue('female'),
            'edad': NumberValue(40),
          },
        ),
        isTrue,
      );
      expect(evalBool('!(3 > 5) || (1 / 0 == 0)'), isTrue);
      expect(evalBool('false && (1 / 0 == 0)'), isFalse);
      expect(evalBool('null == null && null != 0'), isTrue);
    });

    test('if() evalúa de forma perezosa solo la rama seleccionada', () {
      expect(
        evalNum(
          'if(denom == 0, 0, total / denom)',
          vars: {
            'denom': NumberValue(0),
            'total': NumberValue(100),
          },
        ),
        0.0,
      );
      expect(
        evalNum(
          'if(is_set(max_dosis), min(dosis, max_dosis), dosis)',
          vars: {
            'dosis': NumberValue(1500),
            'max_dosis': const NullValue(),
          },
        ),
        1500.0,
      );
      expect(
        evalNum(
          'coalesce(dosis_max, 2000)',
          vars: {'dosis_max': const NullValue()},
        ),
        2000.0,
      );
    });

    test('num() soporta booleanos, scores de select y cadenas numéricas', () {
      expect(
        evalNum(
          'num(confusion) + num(urea_alta) + num(apertura_ocular)',
          vars: {
            'confusion': const BoolValue(true),
            'urea_alta': const BoolValue(false),
            'apertura_ocular': const StringValue('espontanea'),
          },
          scores: {'apertura_ocular': 4.0},
        ),
        5.0,
      );
      expect(evalNum("num('12.5')"), 12.5);
    });
  });

  group('Funciones matemáticas y de fechas calendario', () {
    test('ejecuta funciones matemáticas whitelisted con precisión', () {
      expect(evalNum('abs(-4.2)'), 4.2);
      expect(evalNum('sqrt(81)'), 9.0);
      expect(evalNum('pow(2, 10)'), 1024.0);
      expect(evalNum('min(5, 2, 9, 3)'), 2.0);
      expect(evalNum('max(5, 2, 9, 3)'), 9.0);
      expect(evalNum('clamp(120, 40, 100)'), 100.0);
      expect(evalNum('round(1.005, 2)'), 1.01);
      expect(evalNum('floor(28.9)'), 28.0);
      expect(evalNum('ceil(28.1)'), 29.0);
      expect(evalNum('trunc(-2.9)'), -2.0);
      expect(evalNum('mod(25, 7)'), 4.0);
      expect(evalNum('ln(E)'), closeTo(1.0, 1e-12));
      expect(evalNum('log10(1000)'), closeTo(3.0, 1e-12));
      expect(evalNum('exp(0)'), 1.0);
      expect(evalNum('sign(-42)'), -1.0);
    });

    test('calcula edad gestacional y regla de Naegele sin deriva DST', () {
      final fum = DateValue.parseIso('2026-01-01');
      final ref = DateValue.parseIso('2026-06-15');
      expect(
        evalNum(
          'days_between(fum, ref)',
          vars: {'fum': fum, 'ref': ref},
        ),
        165.0,
      );
      expect(
        evalNum(
          'floor(days_between(fum, ref) / 7)',
          vars: {'fum': fum, 'ref': ref},
        ),
        23.0,
      );
      expect(
        evalNum(
          'mod(days_between(fum, ref), 7)',
          vars: {'fum': fum, 'ref': ref},
        ),
        4.0,
      );

      final fpp = evaluator.evaluateString(
        'add_days(fum, 280)',
        variables: {'fum': fum},
      );
      expect(fpp, equals(DateValue.parseIso('2026-10-08')));
      expect((fpp as DateValue).toIsoDate(), '2026-10-08');
      expect(fpp.toDisplayDate(), '08/10/2026');

      final todayRes = evaluator.evaluateString(
        'today()',
        clock: () => DateTime(2026, 7, 1, 23, 55),
      );
      expect(todayRes, equals(DateValue.parseIso('2026-07-01')));

      expect(
        evalNum(
          'years_between(dob, ref)',
          vars: {
            'dob': DateValue.parseIso('1990-08-20'),
            'ref': DateValue.parseIso('2026-08-19'),
          },
        ),
        35.0,
      );
      expect(
        evalNum(
          'years_between(dob, ref)',
          vars: {
            'dob': DateValue.parseIso('1990-08-20'),
            'ref': DateValue.parseIso('2026-08-20'),
          },
        ),
        36.0,
      );
    });

    test('DateValue.parseIso rechaza fechas inexistentes en calendario', () {
      expect(
        () => DateValue.parseIso('2026-02-29'),
        throwsA(isA<ExpressionEvaluationError>()),
      );
      expect(
        DateValue.parseIso('2024-02-29').toIsoDate(),
        '2024-02-29',
      );
    });
  });

  group('Seguridad, errores de sintaxis y dominios inválidos', () {
    test('rechaza expresiones vacías, paréntesis sin cerrar y tokens extra', () {
      expect(
        () => parser.parse('   '),
        throwsA(isA<ExpressionSyntaxError>()),
      );
      expect(
        () => parser.parse('(1 + 2'),
        throwsA(isA<ExpressionSyntaxError>()),
      );
      expect(
        () => parser.parse('1 + 2 3'),
        throwsA(isA<ExpressionSyntaxError>()),
      );
      expect(
        () => parser.parse("'sin cerrar"),
        throwsA(isA<ExpressionSyntaxError>()),
      );
      expect(
        () => parser.parse('12abc'),
        throwsA(isA<ExpressionSyntaxError>()),
      );
    });

    test('aplica límites de longitud, profundidad AST y presupuesto de operaciones',
        () {
      const shortParser = ExpressionParser(maxLength: 20);
      expect(
        () => shortParser.parse('1 + 2 + 3 + 4 + 5 + 6 + 7'),
        throwsA(isA<ExpressionSyntaxError>()),
      );

      const shallowParser = ExpressionParser(maxDepth: 5);
      expect(
        () => shallowParser.parse('((((((1))))))'),
        throwsA(isA<ExpressionSyntaxError>()),
      );

      const tinyBudget = ExpressionEvaluator(maxOperations: 4);
      expect(
        () => tinyBudget.evaluateString('1 + 2 + 3 + 4 + 5'),
        throwsA(
          isA<ExpressionEvaluationError>()
              .having((e) => e.code, 'code', 'operation_limit_exceeded'),
        ),
      );
    });

    test('rechaza división por cero, dominios inválidos, NaN/Infinity y funciones fuera de whitelist',
        () {
      expect(
        () => evaluator.evaluateString('10 / 0'),
        throwsA(
          isA<ExpressionEvaluationError>()
              .having((e) => e.code, 'code', 'division_by_zero'),
        ),
      );
      expect(
        () => evaluator.evaluateString('sqrt(-1)'),
        throwsA(
          isA<ExpressionEvaluationError>()
              .having((e) => e.code, 'code', 'math_domain_error'),
        ),
      );
      expect(
        () => evaluator.evaluateString('ln(0)'),
        throwsA(
          isA<ExpressionEvaluationError>()
              .having((e) => e.code, 'code', 'math_domain_error'),
        ),
      );
      expect(
        () => evaluator.evaluateString('exp(1000)'),
        throwsA(
          isA<ExpressionEvaluationError>()
              .having((e) => e.code, 'code', 'non_finite_result'),
        ),
      );
      expect(
        () => evaluator.evaluateString('eval("1+1")'),
        throwsA(
          isA<ExpressionEvaluationError>()
              .having((e) => e.code, 'code', 'unknown_function'),
        ),
      );
      expect(
        () => evaluator.evaluateString('pow(2)'),
        throwsA(
          isA<ExpressionEvaluationError>()
              .having((e) => e.code, 'code', 'invalid_arity'),
        ),
      );
    });
  });
}
